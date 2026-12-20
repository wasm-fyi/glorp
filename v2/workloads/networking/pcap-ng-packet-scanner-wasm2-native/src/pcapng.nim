import flowtable

const
  BlkSHB* = 0x0A0D0D0A'u32
  BlkIDB* = 0x00000001'u32
  BlkSPB* = 0x00000003'u32
  BlkISB* = 0x00000005'u32
  BlkEPB* = 0x00000006'u32
  ByteOrderMagic* = 0x1A2B3C4D'u32

  LinkTypeEthernet* = 1'u16
  LinkTypeRaw* = 101'u16

type
  InterfaceDesc* = object
    linkType*: uint16
    snapLen*: uint32
    tsMultNs*: uint64
    tsDiv*: uint64
    isbRecv*: uint64
    isbDrop*: uint64

  ScanStats* = object
    sections*: uint32
    interfaces*: uint32
    epbCount*: uint32
    spbCount*: uint32
    isbCount*: uint32
    ipv4Count*: uint32
    ipv6Count*: uint32
    tcpCount*: uint32
    udpCount*: uint32
    vlanCount*: uint32
    badIpv4Csum*: uint32
    truncatedPkts*: uint32
    parseErrors*: uint32
    epbDrops*: uint64

proc rd16*(buf: openArray[uint8], off: int, bigEndian: bool): uint16 {.inline.} =
  if bigEndian:
    (uint16(buf[off]) shl 8) or uint16(buf[off + 1])
  else:
    uint16(buf[off]) or (uint16(buf[off + 1]) shl 8)

proc rd32*(buf: openArray[uint8], off: int, bigEndian: bool): uint32 {.inline.} =
  if bigEndian:
    (uint32(buf[off]) shl 24) or (uint32(buf[off + 1]) shl 16) or
    (uint32(buf[off + 2]) shl 8) or uint32(buf[off + 3])
  else:
    uint32(buf[off]) or (uint32(buf[off + 1]) shl 8) or
    (uint32(buf[off + 2]) shl 16) or (uint32(buf[off + 3]) shl 24)

proc rd64*(buf: openArray[uint8], off: int, bigEndian: bool): uint64 {.inline.} =
  if bigEndian:
    (uint64(rd32(buf, off, true)) shl 32) or uint64(rd32(buf, off + 4, true))
  else:
    uint64(rd32(buf, off, false)) or (uint64(rd32(buf, off + 4, false)) shl 32)

proc rd16be*(buf: openArray[uint8], off: int): uint16 {.inline.} =
  (uint16(buf[off]) shl 8) or uint16(buf[off + 1])

proc rd32be*(buf: openArray[uint8], off: int): uint32 {.inline.} =
  (uint32(buf[off]) shl 24) or (uint32(buf[off + 1]) shl 16) or
  (uint32(buf[off + 2]) shl 8) or uint32(buf[off + 3])

proc align4(n: int): int {.inline.} =
  (n + 3) and (not 3)

proc ipv4HeaderChecksumOk(pkt: openArray[uint8], ipOff, ihl: int): bool {.inline.} =
  var sum = 0'u32
  var i = 0
  while i < ihl:
    sum += uint32(rd16be(pkt, ipOff + i))
    i += 2
  while (sum shr 16) != 0'u32:
    sum = (sum and 0xFFFF'u32) + (sum shr 16)
  uint16(not sum) == 0'u16

proc dissectPacket(pkt: openArray[uint8], linkType: uint16, capLen, wireLen: uint32,
                   tsNs: uint64, ft: var FlowTable, stats: var ScanStats) =
  if capLen < wireLen:
    stats.truncatedPkts += 1

  var off = 0
  var etherType = 0'u16
  var vlanId = 0'u16

  if linkType == LinkTypeEthernet:
    if pkt.len < 14:
      return
    etherType = rd16be(pkt, 12)
    off = 14
    # Peel up to 2 VLAN tags (802.1Q 0x8100 / 802.1ad 0x88A8)
    for _ in 0 ..< 2:
      if etherType == 0x8100'u16 or etherType == 0x88A8'u16:
        if off + 4 > pkt.len:
          return
        vlanId = rd16be(pkt, off) and 0x0FFF'u16
        etherType = rd16be(pkt, off + 2)
        off += 4
        stats.vlanCount += 1
      else:
        break
  elif linkType == LinkTypeRaw:
    if pkt.len < 1:
      return
    let ver = pkt[0] shr 4
    if ver == 4'u8:
      etherType = 0x0800'u16
    elif ver == 6'u8:
      etherType = 0x86DD'u16
    else:
      return
  else:
    return

  var key: FlowKey
  var l4Off = 0
  var proto = 0'u8

  if etherType == 0x0800'u16:
    if off + 20 > pkt.len:
      return
    let ihl = int(pkt[off] and 0x0F'u8) * 4
    if (pkt[off] shr 4) != 4'u8 or ihl < 20 or off + ihl > pkt.len:
      return
    if not ipv4HeaderChecksumOk(pkt, off, ihl):
      stats.badIpv4Csum += 1
      return
    stats.ipv4Count += 1
    proto = pkt[off + 9]
    key.isV6 = 0
    for i in 0 ..< 4:
      key.srcIp[i] = pkt[off + 12 + i]
      key.dstIp[i] = pkt[off + 16 + i]
    key.proto = proto
    l4Off = off + ihl
  elif etherType == 0x86DD'u16:
    if off + 40 > pkt.len:
      return
    if (pkt[off] shr 4) != 6'u8:
      return
    stats.ipv6Count += 1
    proto = pkt[off + 6]
    key.isV6 = 1
    for i in 0 ..< 16:
      key.srcIp[i] = pkt[off + 8 + i]
      key.dstIp[i] = pkt[off + 24 + i]
    l4Off = off + 40
    # Walk common IPv6 extension headers (Hop-by-Hop=0, Routing=43, Fragment=44, DestOpt=60)
    for _ in 0 ..< 4:
      if proto == 0'u8 or proto == 43'u8 or proto == 60'u8:
        if l4Off + 8 > pkt.len:
          return
        let nextHdr = pkt[l4Off]
        let hdrLen = (int(pkt[l4Off + 1]) + 1) * 8
        if l4Off + hdrLen > pkt.len:
          return
        proto = nextHdr
        l4Off += hdrLen
      elif proto == 44'u8:
        if l4Off + 8 > pkt.len:
          return
        proto = pkt[l4Off]
        l4Off += 8
      else:
        break
    key.proto = proto
  else:
    return

  var tcpFlags = 0'u8
  if proto == 6'u8:
    if l4Off + 14 <= pkt.len:
      key.srcPort = rd16be(pkt, l4Off)
      key.dstPort = rd16be(pkt, l4Off + 2)
      tcpFlags = pkt[l4Off + 13]
      stats.tcpCount += 1
  elif proto == 17'u8:
    if l4Off + 8 <= pkt.len:
      key.srcPort = rd16be(pkt, l4Off)
      key.dstPort = rd16be(pkt, l4Off + 2)
      stats.udpCount += 1

  ft.recordFlow(key, capLen, wireLen, tsNs, tcpFlags, vlanId)

proc computeTsNs(tsRaw: uint64, idb: InterfaceDesc): uint64 {.inline.} =
  if idb.tsDiv <= 1'u64:
    tsRaw * idb.tsMultNs
  else:
    (tsRaw * 1_000_000_000'u64) div idb.tsDiv

proc parseTsResol(resolByte: uint8, multNs: var uint64, divVal: var uint64) =
  if (resolByte and 0x80'u8) == 0'u8:
    let exp = int(resolByte)
    if exp <= 9:
      var m = 1'u64
      for _ in 0 ..< (9 - exp):
        m *= 10'u64
      multNs = m
      divVal = 1'u64
    else:
      multNs = 1'u64
      divVal = 1'u64
  else:
    let exp = int(resolByte and 0x7F'u8)
    if exp <= 30:
      multNs = 1'u64
      divVal = 1'u64 shl exp

proc scanPcapNg*(stream: openArray[uint8], ft: var FlowTable, stats: var ScanStats): bool =
  var ifaces: array[16, InterfaceDesc]
  var numIfaces = 0
  var bigEndian = false
  var off = 0

  while off + 12 <= stream.len:
    let rawType = rd32(stream, off, false)
    var blkType = rawType
    var blkLen = 0'u32

    if rawType == BlkSHB:
      # Peek SHB byte-order magic at off + 8
      if off + 28 > stream.len:
        stats.parseErrors += 1
        return false
      let mLE = rd32(stream, off + 8, false)
      let mBE = rd32(stream, off + 8, true)
      if mLE == ByteOrderMagic:
        bigEndian = false
      elif mBE == ByteOrderMagic:
        bigEndian = true
      else:
        stats.parseErrors += 1
        return false
      blkType = BlkSHB
      blkLen = rd32(stream, off + 4, bigEndian)
    else:
      blkType = rd32(stream, off, bigEndian)
      blkLen = rd32(stream, off + 4, bigEndian)

    if blkLen < 12'u32 or (blkLen and 3'u32) != 0'u32 or off + int(blkLen) > stream.len:
      stats.parseErrors += 1
      return false

    let trailLen = rd32(stream, off + int(blkLen) - 4, bigEndian)
    if trailLen != blkLen:
      stats.parseErrors += 1
      return false

    let bodyStart = off + 8
    let bodyEnd = off + int(blkLen) - 4

    case blkType
    of BlkSHB:
      stats.sections += 1
      numIfaces = 0

    of BlkIDB:
      if bodyStart + 8 > bodyEnd:
        stats.parseErrors += 1
        return false
      if numIfaces < 16:
        let lt = rd16(stream, bodyStart, bigEndian)
        let sl = rd32(stream, bodyStart + 4, bigEndian)
        var desc = InterfaceDesc(
          linkType: lt,
          snapLen: sl,
          tsMultNs: 1000'u64, # PCAPng default: 10^-6 s = 1000 ns
          tsDiv: 1'u64,
        )
        # Parse IDB options (if_tsresol = code 9)
        var o = bodyStart + 8
        while o + 4 <= bodyEnd:
          let optCode = rd16(stream, o, bigEndian)
          let optLen = int(rd16(stream, o + 2, bigEndian))
          o += 4
          if optCode == 0'u16:
            break
          if o + optLen > bodyEnd:
            break
          if optCode == 9'u16 and optLen >= 1:
            parseTsResol(stream[o], desc.tsMultNs, desc.tsDiv)
          o += align4(optLen)
        ifaces[numIfaces] = desc
        numIfaces += 1
        stats.interfaces += 1

    of BlkEPB:
      if bodyStart + 20 > bodyEnd:
        stats.parseErrors += 1
        return false
      let ifId = int(rd32(stream, bodyStart, bigEndian))
      let tsHi = uint64(rd32(stream, bodyStart + 4, bigEndian))
      let tsLo = uint64(rd32(stream, bodyStart + 8, bigEndian))
      let tsRaw = (tsHi shl 32) or tsLo
      let capLen = rd32(stream, bodyStart + 12, bigEndian)
      let origLen = rd32(stream, bodyStart + 16, bigEndian)
      let pktStart = bodyStart + 20
      let pktEnd = pktStart + int(capLen)
      if pktEnd > bodyEnd:
        stats.parseErrors += 1
        return false

      stats.epbCount += 1
      if ifId < numIfaces:
        let tsNs = computeTsNs(tsRaw, ifaces[ifId])
        dissectPacket(stream.toOpenArray(pktStart, pktEnd - 1), ifaces[ifId].linkType,
                      capLen, origLen, tsNs, ft, stats)

      # Parse EPB trailing options (epb_dropcount = code 4)
      var o = pktStart + align4(int(capLen))
      while o + 4 <= bodyEnd:
        let optCode = rd16(stream, o, bigEndian)
        let optLen = int(rd16(stream, o + 2, bigEndian))
        o += 4
        if optCode == 0'u16:
          break
        if o + optLen > bodyEnd:
          break
        if optCode == 4'u16 and optLen == 8:
          stats.epbDrops += rd64(stream, o, bigEndian)
        o += align4(optLen)

    of BlkSPB:
      if bodyStart + 4 > bodyEnd:
        stats.parseErrors += 1
        return false
      let origLen = rd32(stream, bodyStart, bigEndian)
      let capAvail = bodyEnd - (bodyStart + 4)
      var capLen = int(origLen)
      if capLen > capAvail:
        capLen = capAvail
      if numIfaces > 0 and int(ifaces[0].snapLen) > 0 and capLen > int(ifaces[0].snapLen):
        capLen = int(ifaces[0].snapLen)
      stats.spbCount += 1
      if numIfaces > 0 and capLen > 0:
        dissectPacket(stream.toOpenArray(bodyStart + 4, bodyStart + 4 + capLen - 1),
                      ifaces[0].linkType, uint32(capLen), origLen, 0'u64, ft, stats)

    of BlkISB:
      if bodyStart + 12 <= bodyEnd and numIfaces > 0:
        let ifId = int(rd32(stream, bodyStart, bigEndian))
        stats.isbCount += 1
        if ifId < numIfaces:
          var o = bodyStart + 12
          while o + 4 <= bodyEnd:
            let optCode = rd16(stream, o, bigEndian)
            let optLen = int(rd16(stream, o + 2, bigEndian))
            o += 4
            if optCode == 0'u16:
              break
            if o + optLen > bodyEnd:
              break
            if optCode == 4'u16 and optLen == 8:
              ifaces[ifId].isbRecv = rd64(stream, o, bigEndian)
            elif optCode == 5'u16 and optLen == 8:
              ifaces[ifId].isbDrop = rd64(stream, o, bigEndian)
            o += align4(optLen)

    else:
      discard

    off += int(blkLen)

  true
