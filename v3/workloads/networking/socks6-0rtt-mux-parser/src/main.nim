import panicoverride
import socks6

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc putU16(buf: var openArray[uint8], pos: var uint32, v: uint16) =
  buf[pos] = uint8(v shr 8)
  buf[pos + 1] = uint8(v and 0xFF'u16)
  pos += 2'u32

proc putU32(buf: var openArray[uint8], pos: var uint32, v: uint32) =
  buf[pos] = uint8((v shr 24) and 0xFF'u32)
  buf[pos + 1] = uint8((v shr 16) and 0xFF'u32)
  buf[pos + 2] = uint8((v shr 8) and 0xFF'u32)
  buf[pos + 3] = uint8(v and 0xFF'u32)
  pos += 4'u32

proc appendOpt(buf: var openArray[uint8], pos: var uint32, kind: uint16, payloadLen: uint16, seed: uint64) =
  let total = 4'u16 + payloadLen
  let padded = (uint32(total) + 3'u32) and (not 3'u32)
  putU16(buf, pos, kind)
  putU16(buf, pos, total)
  var s = seed
  var i = 0'u32
  while i < uint32(payloadLen):
    let r = splitmix64(s)
    buf[pos + i] = uint8(r and 0xFF'u64)
    inc i
  while i < padded - 4'u32:
    buf[pos + i] = 0'u8
    inc i
  pos += padded - 4'u32

proc buildPacket(
  pkt: var array[1024, uint8],
  idx: uint32,
  token: uint32,
  includeBadMustUnderstand: bool,
  rng: var uint64
): uint32 =
  var pos = 0'u32
  pkt[0] = SOCKS6_VER
  pkt[1] = if (idx and 3'u32) == 2'u32: CMD_UDP_ASSOC else: CMD_CONNECT
  pkt[2] = 0'u8 # optLen placeholder
  pkt[3] = 0'u8
  pkt[4] = uint8((443'u16 + uint16(idx)) shr 8)
  pkt[5] = uint8((443'u16 + uint16(idx)) and 0xFF'u16)
  pkt[6] = 0'u8
  let atyp =
    case idx mod 3'u32
    of 0'u32: ATYP_IPV4
    of 1'u32: ATYP_DOMAIN
    else: ATYP_IPV6
  pkt[7] = atyp
  pos = 8'u32
  if atyp == ATYP_IPV4:
    putU32(pkt, pos, 0x0A000100'u32 + idx)
  elif atyp == ATYP_IPV6:
    for j in 0 ..< 4:
      putU32(pkt, pos, uint32(splitmix64(rng) and 0xFFFFFFFF'u64))
  else:
    const dom = [
      ord('e').uint8, ord('d').uint8, ord('g').uint8, ord('e').uint8,
      ord('.').uint8, ord('g').uint8, ord('l').uint8, ord('o').uint8,
      ord('r').uint8, ord('p').uint8, ord('.').uint8, ord('n').uint8,
      ord('e').uint8, ord('t').uint8
    ]
    pkt[pos] = uint8(dom.len)
    inc pos
    for b in dom:
      pkt[pos] = b
      inc pos
  while (pos and 3'u32) != 0'u32:
    pkt[pos] = 0'u8
    inc pos

  let optStart = pos
  appendOpt(pkt, pos, 1'u16, 4'u16, splitmix64(rng)) # Stack opt
  appendOpt(pkt, pos, 4'u16, 0'u16, 0'u64)           # Session Request
  appendOpt(pkt, pos, 5'u16, 16'u16, splitmix64(rng)) # Session ID
  appendOpt(pkt, pos, 8'u16, 0'u16, 0'u64)           # Idempotency Request

  # Idempotency Expenditure (kind=9, 4-byte token)
  putU16(pkt, pos, 9'u16)
  putU16(pkt, pos, 8'u16)
  putU32(pkt, pos, token)

  # Idempotency Window (kind=10)
  putU16(pkt, pos, 10'u16)
  putU16(pkt, pos, 12'u16)
  putU32(pkt, pos, 100'u32)
  putU32(pkt, pos, 64'u32)

  if includeBadMustUnderstand:
    appendOpt(pkt, pos, 0x8042'u16, 4'u16, 0x1234'u64)

  let optLen = uint16(pos - optStart)
  pkt[2] = uint8(optLen shr 8)
  pkt[3] = uint8(optLen and 0xFF'u16)

  # Add 2 early-data frames + terminator
  for f in 0 ..< 2:
    let flen = uint16(24 + ((int(idx) * 7 + f * 13) mod 64))
    putU16(pkt, pos, flen)
    for b in 0'u16 ..< flen:
      pkt[pos] = uint8((splitmix64(rng) xor uint64(b)) and 0xFF'u64)
      inc pos
  putU16(pkt, pos, 0'u16)
  pos

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()

  var ring = initRing(100'u32, 64'u32)
  var stats = MuxStats(
    framesParsed: 0'u32,
    earlyDataBytes: 0'u64,
    optionsTotal: 0'u32,
    rejectedMustUnderstand: 0'u32,
    digest: 0xCBF29CE484222325'u64
  )
  var rng = 0x736F636B73363072'u64
  var pkt: array[1024, uint8]

  for i in 0'u32 ..< 96'u32:
    # Deliberately test replay on i==17, out-of-window on i==41, bad must-understand on i==53
    var tok = 100'u32 + i
    if i == 17'u32:
      tok = 112'u32 # replay
    elif i == 41'u32:
      tok = 500'u32 # out of window
    let badOpt = (i == 53'u32)
    let plen = buildPacket(pkt, i, tok, badOpt, rng)
    discard parseSocks6Frame(cast[ptr UncheckedArray[uint8]](addr pkt[0]), plen, ring, stats)

  var res = stats.digest
  res = (res * 1099511628211'u64) xor (uint64(stats.framesParsed) shl 32) xor stats.earlyDataBytes
  res = (res * 1099511628211'u64) xor (uint64(ring.accepted) shl 32) xor (uint64(ring.replayed) shl 16) xor uint64(ring.outOfWindow)
  res = (res * 1099511628211'u64) xor (uint64(stats.optionsTotal) shl 16) xor uint64(stats.rejectedMustUnderstand)
  res
