proc glorp_heap_reset*() {.importc: "glorp_heap_reset", cdecl.}
proc jh512_c_init_tables*() {.importc: "jh512_c_init_tables", cdecl.}
proc jh512_c_get_h0*(state: ptr uint8) {.importc: "jh512_c_get_h0", cdecl.}
proc jh512_c_compress*(state: ptr uint8, blk: ptr uint8) {.importc: "jh512_c_compress", cdecl.}

type
  Jh512Ctx* = object
    state*: array[128, uint8]
    buf*: array[64, uint8]
    bufLen*: int
    totalBytes*: uint64

proc init*(ctx: var Jh512Ctx) =
  jh512_c_get_h0(addr ctx.state[0])
  ctx.bufLen = 0
  ctx.totalBytes = 0

proc update*(ctx: var Jh512Ctx, data: openArray[uint8]) =
  var off = 0
  let n = data.len
  ctx.totalBytes += uint64(n)
  while off < n:
    let take = min(64 - ctx.bufLen, n - off)
    for i in 0 ..< take:
      ctx.buf[ctx.bufLen + i] = data[off + i]
    ctx.bufLen += take
    off += take
    if ctx.bufLen == 64:
      jh512_c_compress(addr ctx.state[0], addr ctx.buf[0])
      ctx.bufLen = 0

proc final*(ctx: var Jh512Ctx, digest: var array[64, uint8]) =
  let bitLen = ctx.totalBytes * 8'u64
  var padZeroes: int
  if ctx.bufLen == 0:
    # Even at block boundary, JH appends a 64-byte padding block [0x80, 0.., bitlen]
    ctx.buf[0] = 0x80'u8
    for i in 1 ..< 48:
      ctx.buf[i] = 0'u8
    for i in 48 ..< 56:
      ctx.buf[i] = 0'u8
    for i in 0 ..< 8:
      ctx.buf[56 + i] = uint8((bitLen shr (56 - 8 * i)) and 0xff'u64)
    jh512_c_compress(addr ctx.state[0], addr ctx.buf[0])
  else:
    ctx.buf[ctx.bufLen] = 0x80'u8
    ctx.bufLen += 1
    if ctx.bufLen <= 48:
      padZeroes = 48 - ctx.bufLen
      for i in 0 ..< padZeroes:
        ctx.buf[ctx.bufLen + i] = 0'u8
      for i in 48 ..< 56:
        ctx.buf[i] = 0'u8
      for i in 0 ..< 8:
        ctx.buf[56 + i] = uint8((bitLen shr (56 - 8 * i)) and 0xff'u64)
      jh512_c_compress(addr ctx.state[0], addr ctx.buf[0])
    else:
      for i in ctx.bufLen ..< 64:
        ctx.buf[i] = 0'u8
      jh512_c_compress(addr ctx.state[0], addr ctx.buf[0])
      for i in 0 ..< 56:
        ctx.buf[i] = 0'u8
      for i in 0 ..< 8:
        ctx.buf[56 + i] = uint8((bitLen shr (56 - 8 * i)) and 0xff'u64)
      jh512_c_compress(addr ctx.state[0], addr ctx.buf[0])

  for i in 0 ..< 64:
    digest[i] = ctx.state[64 + i]

proc jh512Hash*(data: openArray[uint8], digest: var array[64, uint8]) =
  var ctx: Jh512Ctx
  ctx.init()
  ctx.update(data)
  ctx.final(digest)

proc hmacJh512*(key: openArray[uint8], msg: openArray[uint8], mac: var array[64, uint8]) =
  var kBlock: array[64, uint8]
  if key.len > 64:
    var kh: array[64, uint8]
    jh512Hash(key, kh)
    for i in 0 ..< 64:
      kBlock[i] = kh[i]
  else:
    for i in 0 ..< key.len:
      kBlock[i] = key[i]
    for i in key.len ..< 64:
      kBlock[i] = 0'u8

  var ipad: array[64, uint8]
  var opad: array[64, uint8]
  for i in 0 ..< 64:
    ipad[i] = kBlock[i] xor 0x36'u8
    opad[i] = kBlock[i] xor 0x5c'u8

  var inner: array[64, uint8]
  var ctx: Jh512Ctx
  ctx.init()
  ctx.update(ipad)
  ctx.update(msg)
  ctx.final(inner)

  ctx.init()
  ctx.update(opad)
  ctx.update(inner)
  ctx.final(mac)
