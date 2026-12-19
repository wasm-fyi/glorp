# SOCKS6 multi-option header parser, idempotency token ring, and 0-RTT mux

const
  SOCKS6_VER* = 0x06'u8
  CMD_NOOP* = 0x00'u8
  CMD_CONNECT* = 0x01'u8
  CMD_BIND* = 0x02'u8
  CMD_UDP_ASSOC* = 0x03'u8

  ATYP_IPV4* = 0x01'u8
  ATYP_DOMAIN* = 0x03'u8
  ATYP_IPV6* = 0x04'u8

  RING_CAP* = 64

type
  Socks6ParseCtx* {.importc: "struct Socks6ParseCtx", header: "socks6_tail.h", bycopy.} = object
    # Defined identically in C helper; mirrored via explicit C struct
    buf*: ptr uint8
    end_off*: uint32
    digest*: uint64
    session_key*: uint64
    opt_count*: uint32
    stack_opts*: uint32
    idem_token*: uint32
    idem_window_base*: uint32
    idem_window_size*: uint32
    has_idem_req*: uint8
    has_idem_exp*: uint8
    has_sess_req*: uint8
    has_sess_id*: uint8
    err_code*: int32

  IdemTokenRing* = object
    baseSeq*: uint32
    winSize*: uint32
    spent*: array[RING_CAP, uint64]
    accepted*: uint32
    replayed*: uint32
    outOfWindow*: uint32

  MuxStats* = object
    framesParsed*: uint32
    earlyDataBytes*: uint64
    optionsTotal*: uint32
    rejectedMustUnderstand*: uint32
    digest*: uint64

proc socks6WalkOptionsTail(ctx: ptr Socks6ParseCtx, startOff: uint32): int32
  {.importc: "socks6_walk_options_tail", cdecl.}

proc xxh64(input: pointer, length: csize_t, seed: uint64): uint64
  {.importc: "XXH64", cdecl.}

proc readBe16(p: ptr UncheckedArray[uint8], off: uint32): uint16 {.inline.} =
  (uint16(p[off]) shl 8) or uint16(p[off + 1])

proc initRing*(baseSeq: uint32, winSize: uint32): IdemTokenRing =
  result.baseSeq = baseSeq
  result.winSize = if winSize > 64'u32: 64'u32 else: winSize
  for i in 0 ..< RING_CAP:
    result.spent[i] = 0'u64
  result.accepted = 0'u32
  result.replayed = 0'u32
  result.outOfWindow = 0'u32

proc checkAndSpendToken*(ring: var IdemTokenRing, token: uint32): int32 =
  # Signed relative offset exercises sign-ext
  let delta = int32(token) - int32(ring.baseSeq)
  if delta < 0 or uint32(delta) >= ring.winSize:
    inc ring.outOfWindow
    return -1'i32
  let slot = uint32(delta) mod uint32(RING_CAP)
  let wordIdx = slot shr 6
  let bitMask = 1'u64 shl (slot and 63'u32)
  # Check bit in 64-entry ring (slot 0..63)
  let idx = (ring.baseSeq + uint32(delta)) mod uint32(RING_CAP)
  if ring.spent[idx] != 0'u64 and ring.spent[idx] == uint64(token) + 1'u64:
    inc ring.replayed
    return -2'i32
  ring.spent[idx] = uint64(token) + 1'u64
  discard wordIdx
  discard bitMask
  inc ring.accepted
  # Advance window base if lowest slot is spent
  while ring.spent[ring.baseSeq mod uint32(RING_CAP)] == uint64(ring.baseSeq) + 1'u64:
    ring.spent[ring.baseSeq mod uint32(RING_CAP)] = 0'u64
    inc ring.baseSeq
  return 0'i32

proc parseSocks6Frame*(
  buf: ptr UncheckedArray[uint8],
  bufLen: uint32,
  ring: var IdemTokenRing,
  stats: var MuxStats
): int32 =
  if bufLen < 8'u32:
    return -10'i32
  if buf[0] != SOCKS6_VER:
    return -11'i32

  let cmd = buf[1]
  let optLen = uint32(readBe16(buf, 2'u32))
  let port = readBe16(buf, 4'u32)
  let atyp = buf[7]

  var pos = 8'u32
  if atyp == ATYP_IPV4:
    if pos + 4'u32 > bufLen: return -12'i32
    pos += 4'u32
  elif atyp == ATYP_IPV6:
    if pos + 16'u32 > bufLen: return -12'i32
    pos += 16'u32
  elif atyp == ATYP_DOMAIN:
    if pos + 1'u32 > bufLen: return -12'i32
    let dlen = uint32(buf[pos])
    pos += 1'u32
    if pos + dlen > bufLen: return -12'i32
    pos += dlen
  else:
    return -13'i32

  # Pad address to 4-byte boundary per SOCKS6 draft
  pos = (pos + 3'u32) and (not 3'u32)
  if pos + optLen > bufLen:
    return -14'i32

  var ctx: Socks6ParseCtx
  ctx.buf = cast[ptr uint8](buf)
  ctx.end_off = pos + optLen
  ctx.digest = stats.digest xor (uint64(cmd) shl 24) xor uint64(port)
  ctx.session_key = 0'u64
  ctx.opt_count = 0'u32
  ctx.stack_opts = 0'u32
  ctx.idem_token = 0'u32
  ctx.idem_window_base = 0'u32
  ctx.idem_window_size = 0'u32
  ctx.has_idem_req = 0'u8
  ctx.has_idem_exp = 0'u8
  ctx.has_sess_req = 0'u8
  ctx.has_sess_id = 0'u8
  ctx.err_code = 0'i32

  let optRc = socks6WalkOptionsTail(addr ctx, pos)
  stats.optionsTotal += ctx.opt_count
  if optRc != 0'i32:
    if optRc == -3'i32:
      inc stats.rejectedMustUnderstand
    stats.digest = ctx.digest xor uint64(uint32(optRc))
    return optRc

  pos = ctx.end_off
  if ctx.has_idem_exp != 0'u8:
    let tokRc = checkAndSpendToken(ring, ctx.idem_token)
    if tokRc != 0'i32:
      stats.digest = ctx.digest xor uint64(uint32(tokRc)) xor uint64(ctx.idem_token)
      return tokRc

  # Remaining bytes are 0-RTT early-data payload framed by 2-byte record chunks
  var earlyRead = 0'u32
  while pos + 2'u32 <= bufLen:
    let fragLen = uint32(readBe16(buf, pos))
    pos += 2'u32
    if fragLen == 0'u32:
      break
    if pos + fragLen > bufLen:
      return -15'i32
    ctx.digest = xxh64(addr buf[pos], csize_t(fragLen), ctx.digest)
    earlyRead += fragLen
    pos += fragLen

  inc stats.framesParsed
  stats.earlyDataBytes += uint64(earlyRead)
  stats.digest = ctx.digest xor ctx.session_key
  return int32(earlyRead)
