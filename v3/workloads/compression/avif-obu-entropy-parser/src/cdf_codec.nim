# 15-bit AV1-style multi-symbol CDF arithmetic encoder and decoder

proc cdf_update_16_relaxed*(cdf: ptr uint16, sym: int32, nsyms: int32) {.importc, cdecl.}

const
  CDF_TOP* = 32768'u32
  RANGE_TOP* = 1'u32 shl 24

type
  CdfModel* = object
    cdf*: array[16, uint16]
    nsyms*: int32

  RangeEncoder* = object
    buf*: ptr UncheckedArray[uint8]
    pos*: int32
    cap*: int32
    low*: uint64
    rng*: uint32
    cache*: uint8
    cacheSize*: uint32
    started*: bool

  RangeDecoder* = object
    buf*: ptr UncheckedArray[uint8]
    pos*: int32
    limit*: int32
    code*: uint32
    rng*: uint32

proc initCdf*(nsyms: int32): CdfModel =
  var m: CdfModel
  m.nsyms = nsyms
  let step = CDF_TOP div uint32(nsyms)
  for i in 0 ..< nsyms - 1:
    m.cdf[i] = uint16(CDF_TOP - uint32(i + 1) * step)
  for i in nsyms - 1 ..< 15:
    m.cdf[i] = 0'u16
  m.cdf[15] = 0'u16 # adaptation counter
  return m

proc initEncoder*(buf: ptr UncheckedArray[uint8], cap: int32): RangeEncoder =
  var e: RangeEncoder
  e.buf = buf
  e.pos = 0
  e.cap = cap
  e.low = 0'u64
  e.rng = 0xffffffff'u32
  e.cache = 0'u8
  e.cacheSize = 0'u32
  e.started = false
  return e

proc emitByte(e: var RangeEncoder, b: uint8) =
  if not e.started:
    # Skip initial dummy cache byte
    e.started = true
    return
  if e.pos < e.cap:
    e.buf[e.pos] = b
    inc e.pos

proc shiftLow(e: var RangeEncoder) =
  let lo32 = uint32(e.low and 0xffffffff'u64)
  let carry = uint8((e.low shr 32) and 0xff'u64)
  if lo32 < 0xff000000'u32 or carry != 0'u8:
    var tmp = e.cache
    while true:
      e.emitByte(uint8((uint32(tmp) + uint32(carry)) and 0xff'u32))
      tmp = 0xff'u8
      if e.cacheSize == 0'u32:
        break
      dec e.cacheSize
    e.cache = uint8((lo32 shr 24) and 0xff'u32)
  else:
    inc e.cacheSize
  e.low = uint64(lo32 shl 8)

proc encodeSymbol*(e: var RangeEncoder, m: var CdfModel, sym: int32) =
  let fl = if sym == 0: CDF_TOP else: uint32(m.cdf[sym - 1])
  let fh = uint32(m.cdf[sym])
  let r = e.rng shr 15
  e.low += uint64(r * fh)
  if fl < CDF_TOP:
    e.rng = r * (fl - fh)
  else:
    e.rng -= r * fh
  while e.rng < RANGE_TOP:
    e.rng = e.rng shl 8
    e.shiftLow()
  cdf_update_16_relaxed(addr m.cdf[0], sym, m.nsyms)

proc finishEncoder*(e: var RangeEncoder): int32 =
  for i in 0 ..< 5:
    e.shiftLow()
  return e.pos

proc initDecoder*(buf: ptr UncheckedArray[uint8], limit: int32): RangeDecoder =
  var d: RangeDecoder
  d.buf = buf
  d.pos = 0
  d.limit = limit
  d.code = 0'u32
  d.rng = 0xffffffff'u32
  for i in 0 ..< 4:
    let b = if d.pos < d.limit: d.buf[d.pos] else: 0'u8
    if d.pos < d.limit: inc d.pos
    d.code = (d.code shl 8) or uint32(b)
  return d

proc decodeSymbol*(d: var RangeDecoder, m: var CdfModel): int32 =
  let r = d.rng shr 15
  var target = d.code div r
  if target >= CDF_TOP:
    target = CDF_TOP - 1'u32

  var sym: int32 = 0
  while sym < m.nsyms - 1:
    if uint32(m.cdf[sym]) <= target:
      break
    inc sym

  let fl = if sym == 0: CDF_TOP else: uint32(m.cdf[sym - 1])
  let fh = uint32(m.cdf[sym])
  d.code -= r * fh
  if fl < CDF_TOP:
    d.rng = r * (fl - fh)
  else:
    d.rng -= r * fh

  while d.rng < RANGE_TOP:
    d.rng = d.rng shl 8
    let b = if d.pos < d.limit: d.buf[d.pos] else: 0'u8
    if d.pos < d.limit: inc d.pos
    d.code = (d.code shl 8) or uint32(b)

  cdf_update_16_relaxed(addr m.cdf[0], sym, m.nsyms)
  return sym
