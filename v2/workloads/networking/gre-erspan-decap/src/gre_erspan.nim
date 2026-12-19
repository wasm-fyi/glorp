{.push checks: off.}

const
  GRE_FLAG_CSUM*    = 0x8000'u16
  GRE_FLAG_KEY*     = 0x2000'u16
  GRE_FLAG_SEQ*     = 0x1000'u16
  GRE_VER_MASK*     = 0x0007'u16

  PROTO_IPV4*       = 0x0800'u16
  PROTO_TEB*        = 0x6558'u16
  PROTO_IPV6*       = 0x86DD'u16
  PROTO_ERSPAN_II*  = 0x88BE'u16
  PROTO_ERSPAN_III* = 0x22EB'u16

  ETH_8021Q*        = 0x8100'u16
  ETH_QINQ*         = 0x88A8'u16

  DECAP_OK*         = 0'u32
  DECAP_ERR_LEN*    = 1'u32
  DECAP_ERR_CSUM*   = 2'u32
  DECAP_ERR_VER*    = 3'u32
  DECAP_ERR_SEQ*    = 4'u32
  DECAP_ERR_PROTO*  = 5'u32

  MAX_TUNNELS*      = 16

type
  TunnelState* = object
    key*: uint32
    lastSeq*: uint32
    rxPackets*: uint32
    seqDrops*: uint32
    active*: bool

  TunnelTable* = object
    entries*: array[MAX_TUNNELS, TunnelState]

  DecapResult* = object
    status*: uint32
    erspanType*: uint8
    sessionId*: uint16
    vlanId*: uint16
    innerEtherType*: uint16
    innerL4Proto*: uint8
    innerPayloadLen*: uint16
    timestamp64*: uint64
    flowHash*: uint32

template rdBe16(p: ptr UncheckedArray[uint8], off: int): uint16 =
  (uint16(p[off]) shl 8) or uint16(p[off + 1])

template rdBe32(p: ptr UncheckedArray[uint8], off: int): uint32 =
  (uint32(p[off]) shl 24) or (uint32(p[off + 1]) shl 16) or
  (uint32(p[off + 2]) shl 8) or uint32(p[off + 3])

proc initTunnelTable*(tbl: ptr TunnelTable) =
  for i in 0..<MAX_TUNNELS:
    tbl.entries[i].key = 0
    tbl.entries[i].lastSeq = 0
    tbl.entries[i].rxPackets = 0
    tbl.entries[i].seqDrops = 0
    tbl.entries[i].active = false

proc rfc1071Checksum*(buf: ptr UncheckedArray[uint8], length: int): uint16 =
  var sum: uint32 = 0
  var i = 0
  while i + 1 < length:
    sum += uint32(rdBe16(buf, i))
    i += 2
  if i < length:
    sum += uint32(buf[i]) shl 8
  while (sum shr 16) != 0:
    sum = (sum and 0xFFFF'u32) + (sum shr 16)
  result = not uint16(sum and 0xFFFF'u32)

proc checkAndUpdateTunnel(tbl: ptr TunnelTable, key: uint32, seq: uint32, hasSeq: bool): uint32 =
  var slot = -1
  for i in 0..<MAX_TUNNELS:
    if tbl.entries[i].active and tbl.entries[i].key == key:
      slot = i
      break
    elif not tbl.entries[i].active and slot < 0:
      slot = i
  if slot < 0:
    slot = int(key and uint32(MAX_TUNNELS - 1))

  if not tbl.entries[slot].active or tbl.entries[slot].key != key:
    tbl.entries[slot].key = key
    tbl.entries[slot].lastSeq = seq
    tbl.entries[slot].rxPackets = 1
    tbl.entries[slot].seqDrops = 0
    tbl.entries[slot].active = true
    return DECAP_OK

  if hasSeq:
    # Signed 32-bit modular sequence delta (exercises sign-ext)
    let delta = int32(seq - tbl.entries[slot].lastSeq)
    if delta <= 0'i32 and delta > -10000'i32:
      tbl.entries[slot].seqDrops += 1
      return DECAP_ERR_SEQ
    tbl.entries[slot].lastSeq = seq

  tbl.entries[slot].rxPackets += 1
  return DECAP_OK

proc parseInnerEthernet*(buf: ptr UncheckedArray[uint8], startOff: int, pktLen: int): (uint32, uint16, uint8, uint16, uint32) =
  ## Inner L2/L3/L4 cursor returning (status, innerEtherType, innerL4Proto, payloadLen, flowHash).
  if startOff + 14 > pktLen:
    return (DECAP_ERR_LEN, 0'u16, 0'u8, 0'u16, 0'u32)

  var cur = startOff + 12
  var ethType = rdBe16(buf, cur)
  cur += 2

  var innerVlan: uint16 = 0
  if ethType == ETH_8021Q or ethType == ETH_QINQ:
    if cur + 4 > pktLen:
      return (DECAP_ERR_LEN, 0'u16, 0'u8, 0'u16, 0'u32)
    innerVlan = rdBe16(buf, cur) and 0x0FFF'u16
    ethType = rdBe16(buf, cur + 2)
    cur += 4

  var fhash: uint32 = uint32(innerVlan) xor rdBe32(buf, startOff) xor rdBe32(buf, startOff + 6)
  var l4Proto: uint8 = 0
  var plen: uint16 = uint16(pktLen - cur)

  if ethType == PROTO_IPV4 and cur + 20 <= pktLen:
    let ihl = int(buf[cur] and 0x0F'u8) * 4
    l4Proto = buf[cur + 9]
    let srcIp = rdBe32(buf, cur + 12)
    let dstIp = rdBe32(buf, cur + 16)
    fhash = fhash xor srcIp xor (dstIp * 0x9E3779B9'u32)
    if ihl >= 20 and cur + ihl + 4 <= pktLen:
      fhash = fhash xor rdBe32(buf, cur + ihl)
  elif ethType == PROTO_IPV6 and cur + 40 <= pktLen:
    l4Proto = buf[cur + 6]
    let s0 = rdBe32(buf, cur + 8)
    let d0 = rdBe32(buf, cur + 24)
    fhash = fhash xor s0 xor (d0 * 0x85EBCA6B'u32)
    if cur + 44 <= pktLen:
      fhash = fhash xor rdBe32(buf, cur + 40)

  return (DECAP_OK, ethType, l4Proto, plen, fhash)

proc decapGreErspan*(
  tbl: ptr TunnelTable,
  pkt: ptr UncheckedArray[uint8],
  pktLen: int
): DecapResult =
  var res: DecapResult
  if pktLen < 4:
    res.status = DECAP_ERR_LEN
    return res

  let flags = rdBe16(pkt, 0)
  let proto = rdBe16(pkt, 2)
  if (flags and GRE_VER_MASK) != 0'u16:
    res.status = DECAP_ERR_VER
    return res

  let hasCsum = (flags and GRE_FLAG_CSUM) != 0'u16
  let hasKey  = (flags and GRE_FLAG_KEY) != 0'u16
  let hasSeq  = (flags and GRE_FLAG_SEQ) != 0'u16

  if hasCsum:
    if rfc1071Checksum(pkt, pktLen) != 0'u16:
      res.status = DECAP_ERR_CSUM
      return res

  var off = 4
  if hasCsum:
    if off + 4 > pktLen:
      res.status = DECAP_ERR_LEN
      return res
    off += 4 # checksum + reserved1

  var tunKey: uint32 = 0
  if hasKey:
    if off + 4 > pktLen:
      res.status = DECAP_ERR_LEN
      return res
    tunKey = rdBe32(pkt, off)
    off += 4

  var tunSeq: uint32 = 0
  if hasSeq:
    if off + 4 > pktLen:
      res.status = DECAP_ERR_LEN
      return res
    tunSeq = rdBe32(pkt, off)
    off += 4

  if hasKey or hasSeq:
    let st = checkAndUpdateTunnel(tbl, tunKey, tunSeq, hasSeq)
    if st != DECAP_OK:
      res.status = st
      return res

  if proto == PROTO_ERSPAN_II:
    # ERSPAN Type II: 8-byte header (Ver=1, VLAN, CoS/En/T/SessionID, Index)
    if off + 8 > pktLen:
      res.status = DECAP_ERR_LEN
      return res
    let w0 = rdBe32(pkt, off)
    let w1 = rdBe32(pkt, off + 4)
    let ver = uint8((w0 shr 28) and 0xF'u32)
    if ver != 1'u8:
      res.status = DECAP_ERR_VER
      return res
    res.erspanType = 2'u8
    res.vlanId = uint16((w0 shr 16) and 0x0FFF'u32)
    res.sessionId = uint16(w0 and 0x03FF'u32)
    # Type II has 20-bit Index / port field; synthesize timestamp tag from sequence + index
    res.timestamp64 = (uint64(tunSeq) shl 20) or uint64(w1 and 0x000FFFFF'u32)
    off += 8

    let (l2Status, et, l4p, plen, fhash) = parseInnerEthernet(pkt, off, pktLen)
    res.status = l2Status
    res.innerEtherType = et
    res.innerL4Proto = l4p
    res.innerPayloadLen = plen
    res.flowHash = fhash
    return res

  elif proto == PROTO_ERSPAN_III:
    # ERSPAN Type III: 12-byte base header + optional 8-byte Platform Subheader (O bit)
    if off + 12 > pktLen:
      res.status = DECAP_ERR_LEN
      return res
    let w0 = rdBe32(pkt, off)
    let tsLo = rdBe32(pkt, off + 4)
    let w2 = rdBe32(pkt, off + 8)
    let ver = uint8((w0 shr 28) and 0xF'u32)
    if ver != 2'u8:
      res.status = DECAP_ERR_VER
      return res
    res.erspanType = 3'u8
    res.vlanId = uint16((w0 shr 16) and 0x0FFF'u32)
    res.sessionId = uint16(w0 and 0x03FF'u32)
    let hasOptSubhdr = (w2 and 0x00000001'u32) != 0'u32
    let hwId = uint16((w2 shr 4) and 0x003F'u32)
    off += 12

    var tsHi: uint32 = uint32(hwId)
    if hasOptSubhdr:
      if off + 8 > pktLen:
        res.status = DECAP_ERR_LEN
        return res
      let sw0 = rdBe32(pkt, off)
      let sw1 = rdBe32(pkt, off + 4)
      tsHi = sw0 xor sw1
      off += 8

    res.timestamp64 = (uint64(tsHi) shl 32) or uint64(tsLo)
    let (l2Status, et, l4p, plen, fhash) = parseInnerEthernet(pkt, off, pktLen)
    res.status = l2Status
    res.innerEtherType = et
    res.innerL4Proto = l4p
    res.innerPayloadLen = plen
    res.flowHash = fhash
    return res

  elif proto == PROTO_TEB:
    res.erspanType = 0'u8
    res.timestamp64 = uint64(tunSeq)
    let (l2Status, et, l4p, plen, fhash) = parseInnerEthernet(pkt, off, pktLen)
    res.status = l2Status
    res.innerEtherType = et
    res.innerL4Proto = l4p
    res.innerPayloadLen = plen
    res.flowHash = fhash
    return res

  res.status = DECAP_ERR_PROTO
  return res
