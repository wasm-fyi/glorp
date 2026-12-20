{.push checks: off.}

import gre_erspan

var
  gTable: TunnelTable
  gPkt: array[512, uint8]

template wrBe16(p: ptr UncheckedArray[uint8], off: int, v: uint16) =
  p[off] = uint8((v shr 8) and 0xFF'u16)
  p[off + 1] = uint8(v and 0xFF'u16)

template wrBe32(p: ptr UncheckedArray[uint8], off: int, v: uint32) =
  p[off] = uint8((v shr 24) and 0xFF'u32)
  p[off + 1] = uint8((v shr 16) and 0xFF'u32)
  p[off + 2] = uint8((v shr 8) and 0xFF'u32)
  p[off + 3] = uint8(v and 0xFF'u32)

proc fnv1a64(h: uint64, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc buildPacket(idx: uint32): int =
  let buf = cast[ptr UncheckedArray[uint8]](addr gPkt[0])
  let mode = idx mod 3'u32
  let useCsum = (idx and 1'u32) == 0'u32
  let useKey = true
  let useSeq = true

  var flags: uint16 = 0
  if useCsum: flags = flags or GRE_FLAG_CSUM
  if useKey: flags = flags or GRE_FLAG_KEY
  if useSeq: flags = flags or GRE_FLAG_SEQ

  let proto = if mode == 0'u32: PROTO_ERSPAN_II
              elif mode == 1'u32: PROTO_ERSPAN_III
              else: PROTO_TEB

  wrBe16(buf, 0, flags)
  wrBe16(buf, 2, proto)
  var off = 4
  if useCsum:
    wrBe32(buf, off, 0'u32)
    off += 4

  let tunKey = 0x1000'u32 + (idx and 7'u32)
  wrBe32(buf, off, tunKey)
  off += 4

  # Inject occasional stale sequence number (every 41st packet)
  let seqNum = if (idx mod 41'u32) == 40'u32: idx else: idx + 100'u32
  wrBe32(buf, off, seqNum)
  off += 4

  if proto == PROTO_ERSPAN_II:
    let vlan = (100'u32 + (idx and 31'u32)) and 0x0FFF'u32
    let sid = (idx and 0x03FF'u32)
    let w0 = (1'u32 shl 28) or (vlan shl 16) or sid
    let w1 = 0x00050000'u32 or (idx and 0xFFFF'u32)
    wrBe32(buf, off, w0)
    wrBe32(buf, off + 4, w1)
    off += 8
  elif proto == PROTO_ERSPAN_III:
    let vlan = (200'u32 + (idx and 63'u32)) and 0x0FFF'u32
    let sid = (idx * 3'u32) and 0x03FF'u32
    let hasOpt = (idx and 2'u32) != 0'u32
    let w0 = (2'u32 shl 28) or (vlan shl 16) or sid
    let tsLo = 0x65000000'u32 + idx * 1000'u32
    let w2 = (0x15'u32 shl 4) or (if hasOpt: 1'u32 else: 0'u32)
    wrBe32(buf, off, w0)
    wrBe32(buf, off + 4, tsLo)
    wrBe32(buf, off + 8, w2)
    off += 12
    if hasOpt:
      wrBe32(buf, off, 0x00001710'u32)
      wrBe32(buf, off + 4, 0xAABBCCDD'u32 xor idx)
      off += 8

  # Inner Ethernet header + optional 802.1Q tag + IPv4/IPv6 + L4 ports
  for m in 0..<12:
    buf[off + m] = uint8((idx + uint32(m * 7)) and 0xFF'u32)
  off += 12

  if (idx and 4'u32) != 0'u32:
    wrBe16(buf, off, ETH_8021Q)
    wrBe16(buf, off + 2, uint16(300'u32 + (idx and 15'u32)))
    off += 4

  let isV6 = (idx mod 5'u32) == 0'u32
  if isV6:
    wrBe16(buf, off, PROTO_IPV6)
    off += 2
    buf[off] = 0x60'u8
    buf[off + 6] = 17'u8 # UDP
    for k in 8..<40:
      buf[off + k] = uint8((idx * 13'u32 + uint32(k)) and 0xFF'u32)
    off += 40
  else:
    wrBe16(buf, off, PROTO_IPV4)
    off += 2
    buf[off] = 0x45'u8
    buf[off + 9] = 6'u8 # TCP
    wrBe32(buf, off + 12, 0x0A000001'u32 + idx)
    wrBe32(buf, off + 16, 0xC0A80101'u32 + (idx shl 4))
    off += 20

  # 32 bytes L4 payload
  for k in 0..<32:
    buf[off + k] = uint8((idx * 29'u32 + uint32(k * 3)) and 0xFF'u32)
  off += 32

  if useCsum:
    let csum = rfc1071Checksum(buf, off)
    wrBe16(buf, 4, csum)
    # Inject bad checksum on every 59th packet
    if (idx mod 59'u32) == 58'u32:
      buf[off - 1] = buf[off - 1] xor 0xFF'u8

  return off

proc benchmark*(): uint64 {.exportc, cdecl.} =
  initTunnelTable(addr gTable)
  let pktPtr = cast[ptr UncheckedArray[uint8]](addr gPkt[0])

  var h: uint64 = 14695981039346656037'u64
  for i in 0'u32..<512'u32:
    let pktLen = buildPacket(i)
    let r = decapGreErspan(addr gTable, pktPtr, pktLen)
    h = fnv1a64(h, uint64(r.status) or (uint64(r.erspanType) shl 8) or
                   (uint64(r.vlanId) shl 16) or (uint64(r.sessionId) shl 32))
    h = fnv1a64(h, r.timestamp64 xor uint64(r.flowHash))

  for t in 0..<MAX_TUNNELS:
    if gTable.entries[t].active:
      h = fnv1a64(h, (uint64(gTable.entries[t].rxPackets) shl 32) or uint64(gTable.entries[t].seqDrops))

  return h
