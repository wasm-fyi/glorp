import flowtable
import pcapng

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = (acc xor ((v shr (s * 8)) and 0xFF'u64)) * 1099511628211'u64
  acc

proc xorshift64(s: var uint64): uint64 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  s = x
  x

proc pushU16(buf: var seq[uint8], v: uint16, be: bool) =
  if be:
    buf.add(uint8(v shr 8))
    buf.add(uint8(v and 0xFF'u16))
  else:
    buf.add(uint8(v and 0xFF'u16))
    buf.add(uint8(v shr 8))

proc pushU32(buf: var seq[uint8], v: uint32, be: bool) =
  if be:
    buf.add(uint8((v shr 24) and 0xFF'u32))
    buf.add(uint8((v shr 16) and 0xFF'u32))
    buf.add(uint8((v shr 8) and 0xFF'u32))
    buf.add(uint8(v and 0xFF'u32))
  else:
    buf.add(uint8(v and 0xFF'u32))
    buf.add(uint8((v shr 8) and 0xFF'u32))
    buf.add(uint8((v shr 16) and 0xFF'u32))
    buf.add(uint8((v shr 24) and 0xFF'u32))

proc pushU64(buf: var seq[uint8], v: uint64, be: bool) =
  if be:
    pushU32(buf, uint32(v shr 32), true)
    pushU32(buf, uint32(v and 0xFFFFFFFF'u64), true)
  else:
    pushU32(buf, uint32(v and 0xFFFFFFFF'u64), false)
    pushU32(buf, uint32(v shr 32), false)

proc pushU16BE(buf: var seq[uint8], v: uint16) =
  buf.add(uint8(v shr 8))
  buf.add(uint8(v and 0xFF'u16))

proc pushU32BE(buf: var seq[uint8], v: uint32) =
  buf.add(uint8((v shr 24) and 0xFF'u32))
  buf.add(uint8((v shr 16) and 0xFF'u32))
  buf.add(uint8((v shr 8) and 0xFF'u32))
  buf.add(uint8(v and 0xFF'u32))

proc emitBlock(dst: var seq[uint8], blkType: uint32, body: openArray[uint8], be: bool) =
  let pad = (4 - (body.len and 3)) and 3
  let totalLen = uint32(12 + body.len + pad)
  pushU32(dst, blkType, be)
  pushU32(dst, totalLen, be)
  for b in body:
    dst.add(b)
  for _ in 0 ..< pad:
    dst.add(0'u8)
  pushU32(dst, totalLen, be)

proc emitSHB(dst: var seq[uint8], be: bool) =
  var body = newSeq[uint8]()
  pushU32(body, ByteOrderMagic, be)
  pushU16(body, 1'u16, be) # major
  pushU16(body, 0'u16, be) # minor
  pushU64(body, 0xFFFFFFFFFFFFFFFF'u64, be)
  emitBlock(dst, BlkSHB, body, be)

proc emitIDB(dst: var seq[uint8], linkType: uint16, snapLen: uint32, tsResol: uint8, be: bool) =
  var body = newSeq[uint8]()
  pushU16(body, linkType, be)
  pushU16(body, 0'u16, be)
  pushU32(body, snapLen, be)
  # Option 9: if_tsresol (1 byte + 3 pad)
  pushU16(body, 9'u16, be)
  pushU16(body, 1'u16, be)
  body.add(tsResol)
  body.add(0'u8)
  body.add(0'u8)
  body.add(0'u8)
  # End of options
  pushU16(body, 0'u16, be)
  pushU16(body, 0'u16, be)
  emitBlock(dst, BlkIDB, body, be)

proc emitEPB(dst: var seq[uint8], ifId: uint32, ts: uint64, pkt: openArray[uint8],
             origLen: uint32, drops: uint64, be: bool) =
  var body = newSeq[uint8]()
  pushU32(body, ifId, be)
  pushU32(body, uint32(ts shr 32), be)
  pushU32(body, uint32(ts and 0xFFFFFFFF'u64), be)
  pushU32(body, uint32(pkt.len), be)
  pushU32(body, origLen, be)
  for b in pkt:
    body.add(b)
  let pad = (4 - (pkt.len and 3)) and 3
  for _ in 0 ..< pad:
    body.add(0'u8)
  if drops > 0'u64:
    pushU16(body, 4'u16, be)
    pushU16(body, 8'u16, be)
    pushU64(body, drops, be)
    pushU16(body, 0'u16, be)
    pushU16(body, 0'u16, be)
  emitBlock(dst, BlkEPB, body, be)

proc buildEthernetIpFrame(srcIp, dstIp: uint32, sport, dport: uint16, proto, tcpFlags: uint8,
                          payloadLen: int, vlanId: uint16, badCsum: bool): seq[uint8] =
  result = newSeq[uint8]()
  # Dest MAC + Src MAC
  for i in 0 ..< 12:
    result.add(uint8(0x10 + i))
  if vlanId != 0'u16:
    pushU16BE(result, 0x8100'u16)
    pushU16BE(result, vlanId)
  pushU16BE(result, 0x0800'u16)

  let ipStart = result.len
  let l4Len = if proto == 6'u8: 20 else: 8
  let totalIpLen = uint16(20 + l4Len + payloadLen)
  result.add(0x45'u8)
  result.add(0x00'u8)
  pushU16BE(result, totalIpLen)
  pushU16BE(result, 0x1234'u16)
  pushU16BE(result, 0x4000'u16)
  result.add(64'u8)
  result.add(proto)
  let csumPos = result.len
  pushU16BE(result, 0'u16)
  pushU32BE(result, srcIp)
  pushU32BE(result, dstIp)

  # Compute IPv4 header checksum
  var sum = 0'u32
  var i = 0
  while i < 20:
    sum += uint32(rd16be(result, ipStart + i))
    i += 2
  while (sum shr 16) != 0'u32:
    sum = (sum and 0xFFFF'u32) + (sum shr 16)
  var csum = uint16(not sum)
  if badCsum:
    csum = csum xor 0x00FF'u16
  result[csumPos] = uint8(csum shr 8)
  result[csumPos + 1] = uint8(csum and 0xFF'u16)

  if proto == 6'u8:
    pushU16BE(result, sport)
    pushU16BE(result, dport)
    pushU32BE(result, 1000'u32)
    pushU32BE(result, 0'u32)
    result.add(0x50'u8)
    result.add(tcpFlags)
    pushU16BE(result, 65535'u16)
    pushU16BE(result, 0'u16)
    pushU16BE(result, 0'u16)
  else:
    pushU16BE(result, sport)
    pushU16BE(result, dport)
    pushU16BE(result, uint16(8 + payloadLen))
    pushU16BE(result, 0'u16)

  for k in 0 ..< payloadLen:
    result.add(uint8((k * 13 + 7) and 0xFF))

proc buildEthernetIpv6Frame(srcHi, srcLo, dstHi, dstLo: uint64, sport, dport: uint16,
                            proto, tcpFlags: uint8, payloadLen: int): seq[uint8] =
  result = newSeq[uint8]()
  for i in 0 ..< 12:
    result.add(uint8(0xA0 + i))
  pushU16BE(result, 0x86DD'u16)

  let l4Len = if proto == 6'u8: 20 else: 8
  # Include an 8-byte Routing extension header (43) before L4
  let ipPayloadLen = uint16(8 + l4Len + payloadLen)
  result.add(0x60'u8)
  result.add(0x00'u8)
  pushU16BE(result, 0'u16)
  pushU16BE(result, ipPayloadLen)
  result.add(43'u8) # Next header: Routing
  result.add(64'u8)
  pushU32BE(result, uint32(srcHi shr 32))
  pushU32BE(result, uint32(srcHi and 0xFFFFFFFF'u64))
  pushU32BE(result, uint32(srcLo shr 32))
  pushU32BE(result, uint32(srcLo and 0xFFFFFFFF'u64))
  pushU32BE(result, uint32(dstHi shr 32))
  pushU32BE(result, uint32(dstHi and 0xFFFFFFFF'u64))
  pushU32BE(result, uint32(dstLo shr 32))
  pushU32BE(result, uint32(dstLo and 0xFFFFFFFF'u64))

  # 8-byte Routing extension header
  result.add(proto)
  result.add(0'u8) # hdr ext len = 0 -> (0+1)*8 = 8 bytes
  result.add(0'u8)
  result.add(0'u8)
  pushU32BE(result, 0'u32)

  if proto == 6'u8:
    pushU16BE(result, sport)
    pushU16BE(result, dport)
    pushU32BE(result, 2000'u32)
    pushU32BE(result, 1'u32)
    result.add(0x50'u8)
    result.add(tcpFlags)
    pushU16BE(result, 32768'u16)
    pushU16BE(result, 0'u16)
    pushU16BE(result, 0'u16)
  else:
    pushU16BE(result, sport)
    pushU16BE(result, dport)
    pushU16BE(result, uint16(8 + payloadLen))
    pushU16BE(result, 0'u16)

  for k in 0 ..< payloadLen:
    result.add(uint8((k * 17 + 3) and 0xFF))

proc verifyKat(): uint64 =
  var stream = newSeq[uint8]()
  # Little-endian section with tsresol=6 (microseconds)
  emitSHB(stream, false)
  emitIDB(stream, LinkTypeEthernet, 1518'u32, 6'u8, false)
  let f1 = buildEthernetIpFrame(0xC0000201'u32, 0xC6336402'u32, 12345'u16, 443'u16, 6'u8, 0x02'u8, 20, 100'u16, false)
  emitEPB(stream, 0'u32, 1000'u64, f1, uint32(f1.len), 0'u64, false)
  # Bad IPv4 checksum frame (must be rejected)
  let fBad = buildEthernetIpFrame(0xC0000201'u32, 0xC6336402'u32, 12345'u16, 443'u16, 6'u8, 0x10'u8, 20, 100'u16, true)
  emitEPB(stream, 0'u32, 2000'u64, fBad, uint32(fBad.len), 0'u64, false)

  # Big-endian section with tsresol=9 (nanoseconds) + IPv6 Routing ext header
  emitSHB(stream, true)
  emitIDB(stream, LinkTypeEthernet, 1518'u32, 9'u8, true)
  let f2 = buildEthernetIpv6Frame(0x20010db800000000'u64, 1'u64, 0x20010db800000000'u64, 2'u64, 5353'u16, 53'u16, 17'u8, 0'u8, 64)
  emitEPB(stream, 0'u32, 5_000_000'u64, f2, uint32(f2.len), 2'u64, true)

  var ft: FlowTable
  initFlowTable(ft)
  var stats: ScanStats
  if not scanPcapNg(stream, ft, stats):
    return 0xDEAD0001'u64
  if stats.sections != 2'u32 or stats.epbCount != 3'u32 or stats.badIpv4Csum != 1'u32:
    return 0xDEAD0002'u64
  if stats.vlanCount != 2'u32 or stats.ipv4Count != 1'u32 or stats.ipv6Count != 1'u32:
    return 0xDEAD0003'u64
  if ft.count != 2'u32 or stats.epbDrops != 2'u64:
    return 0xDEAD0004'u64
  0'u64

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let katErr = verifyKat()
  if katErr != 0'u64:
    return katErr

  var stream = newSeqOfCap[uint8](600 * 1024)
  var rng = 0x9E3779B97F4A7C15'u64

  # Section 0: Little-Endian, Ethernet + Raw IP interfaces
  emitSHB(stream, false)
  emitIDB(stream, LinkTypeEthernet, 1518'u32, 6'u8, false)
  emitIDB(stream, LinkTypeRaw, 1500'u32, 9'u8, false)

  let dstPorts = [80'u16, 443'u16, 22'u16, 53'u16, 8080'u16, 3306'u16, 9092'u16, 8443'u16]
  let paySizes = [20, 64, 180, 420, 880, 1200]

  for i in 0 ..< 550:
    let r = xorshift64(rng)
    let srcIp = 0x0A000000'u32 or uint32(r and 0x3F'u64)
    let dstIp = 0xC0000200'u32 or uint32((r shr 6) and 0x3F'u64)
    let sport = 1024'u16 + uint16((r shr 12) and 0x1F'u64)
    let dport = dstPorts[int((r shr 17) and 7'u64)]
    let isTcp = ((r shr 20) and 3'u64) != 0'u64
    let proto = if isTcp: 6'u8 else: 17'u8
    let flags = if isTcp: uint8((r shr 22) and 0x1F'u64) else: 0'u8
    let payLen = paySizes[int((r shr 27) mod 6'u64)]
    let vlan = if (i mod 5) == 0: uint16(100 + (i and 7)) else: 0'u16

    if (i mod 4) == 0:
      let f6 = buildEthernetIpv6Frame(
        0x20010db800010000'u64, uint64((r and 0x1F'u64) + 1'u64),
        0x2606470000010000'u64, uint64(((r shr 5) and 0x1F'u64) + 1'u64),
        sport, dport, proto, flags, payLen)
      emitEPB(stream, 0'u32, uint64(1734560000'u64 * 1_000_000'u64 + uint64(i) * 500'u64),
              f6, uint32(f6.len), 0'u64, false)
    else:
      let f4 = buildEthernetIpFrame(srcIp, dstIp, sport, dport, proto, flags, payLen, vlan, (i mod 97) == 0)
      let origLen = uint32(f4.len)
      # Simulate occasional snaplen truncation
      if (i mod 41) == 0 and f4.len > 128:
        emitEPB(stream, 0'u32, uint64(1734560000'u64 * 1_000_000'u64 + uint64(i) * 500'u64),
                f4.toOpenArray(0, 127), origLen, 1'u64, false)
      else:
        emitEPB(stream, 0'u32, uint64(1734560000'u64 * 1_000_000'u64 + uint64(i) * 500'u64),
                f4, origLen, 0'u64, false)

  # Section 1: Big-Endian section
  emitSHB(stream, true)
  emitIDB(stream, LinkTypeEthernet, 1518'u32, 9'u8, true)
  for i in 0 ..< 350:
    let r = xorshift64(rng)
    let srcIp = 0xAC100000'u32 or uint32(r and 0x1F'u64)
    let dstIp = 0xC6336400'u32 or uint32((r shr 6) and 0x1F'u64)
    let sport = 2048'u16 + uint16((r shr 12) and 0x1F'u64)
    let dport = dstPorts[int((r shr 17) and 7'u64)]
    let proto = if ((r shr 20) and 1'u64) == 0'u64: 6'u8 else: 17'u8
    let flags = if proto == 6'u8: uint8((r shr 22) and 0x1F'u64) else: 0'u8
    let payLen = paySizes[int((r shr 27) mod 6'u64)]
    let f4 = buildEthernetIpFrame(srcIp, dstIp, sport, dport, proto, flags, payLen, 200'u16, false)
    emitEPB(stream, 0'u32, uint64(i) * 250_000'u64, f4, uint32(f4.len), 0'u64, true)

  var ft: FlowTable
  initFlowTable(ft)
  var stats: ScanStats
  if not scanPcapNg(stream, ft, stats):
    return 0xDEAD0005'u64

  var h = 14695981039346656037'u64
  h = fnv64(h, uint64(stats.sections))
  h = fnv64(h, uint64(stats.interfaces))
  h = fnv64(h, uint64(stats.epbCount))
  h = fnv64(h, uint64(stats.ipv4Count))
  h = fnv64(h, uint64(stats.ipv6Count))
  h = fnv64(h, uint64(stats.tcpCount))
  h = fnv64(h, uint64(stats.udpCount))
  h = fnv64(h, uint64(stats.vlanCount))
  h = fnv64(h, uint64(stats.badIpv4Csum))
  h = fnv64(h, uint64(stats.truncatedPkts))
  h = fnv64(h, stats.epbDrops)
  h = fnv64(h, uint64(ft.count))
  h = fnv64(h, ft.totalPackets)
  h = fnv64(h, ft.totalCapturedBytes)
  h = fnv64(h, ft.totalWireBytes)

  for i in 0 ..< FlowTableCap:
    if ft.entries[i].used:
      h = fnv64(h, ft.entries[i].hash)
      h = fnv64(h, uint64(ft.entries[i].packets))
      h = fnv64(h, ft.entries[i].wireBytes)
      h = fnv64(h, ft.entries[i].lastTsNs)
      h = fnv64(h, uint64(ft.entries[i].tcpFlagsOr))
      h = fnv64(h, uint64(ft.entries[i].vlanId))
      for b in 0 ..< HistBins:
        if ft.entries[i].hist[b] > 0'u32:
          h = fnv64(h, (uint64(b) shl 32) or uint64(ft.entries[i].hist[b]))

  result = h
