const
  K256: array[64, uint32] = [
    0x428a2f98'u32, 0x71374491'u32, 0xb5c0fbcf'u32, 0xe9b5dba5'u32,
    0x3956c25b'u32, 0x59f111f1'u32, 0x923f82a4'u32, 0xab1c5ed5'u32,
    0xd807aa98'u32, 0x12835b01'u32, 0x243185be'u32, 0x550c7dc3'u32,
    0x72be5d74'u32, 0x80deb1fe'u32, 0x9bdc06a7'u32, 0xc19bf174'u32,
    0xe49b69c1'u32, 0xefbe4786'u32, 0x0fc19dc6'u32, 0x240ca1cc'u32,
    0x2de92c6f'u32, 0x4a7484aa'u32, 0x5cb0a9dc'u32, 0x76f988da'u32,
    0x983e5152'u32, 0xa831c66d'u32, 0xb00327c8'u32, 0xbf597fc7'u32,
    0xc6e00bf3'u32, 0xd5a79147'u32, 0x06ca6351'u32, 0x14292967'u32,
    0x27b70a85'u32, 0x2e1b2138'u32, 0x4d2c6dfc'u32, 0x53380d13'u32,
    0x650a7354'u32, 0x766a0abb'u32, 0x81c2c92e'u32, 0x92722c85'u32,
    0xa2bfe8a1'u32, 0xa81a664b'u32, 0xc24b8b70'u32, 0xc76c51a3'u32,
    0xd192e819'u32, 0xd6990624'u32, 0xf40e3585'u32, 0x106aa070'u32,
    0x19a4c116'u32, 0x1e376c08'u32, 0x2748774c'u32, 0x34b0bcb5'u32,
    0x391c0cb3'u32, 0x4ed8aa4a'u32, 0x5b9cca4f'u32, 0x682e6ff3'u32,
    0x748f82ee'u32, 0x78a5636f'u32, 0x84c87814'u32, 0x8cc70208'u32,
    0x90befffa'u32, 0xa4506ceb'u32, 0xbef9a3f7'u32, 0xc67178f2'u32
  ]

type
  Sha256Ctx* = object
    state: array[8, uint32]
    buf: array[64, byte]
    bitLen: uint64
    bufLen: int

template rotr32(x: uint32, n: uint32): uint32 =
  (x shr n) or (x shl (32'u32 - n))

proc sha256Transform(ctx: var Sha256Ctx, blk: ptr array[64, byte]) =
  var w: array[64, uint32]
  for i in 0 ..< 16:
    let j = i * 4
    w[i] = (uint32(blk[j]) shl 24) or (uint32(blk[j + 1]) shl 16) or
           (uint32(blk[j + 2]) shl 8) or uint32(blk[j + 3])
  for i in 16 ..< 64:
    let s0 = rotr32(w[i - 15], 7) xor rotr32(w[i - 15], 18) xor (w[i - 15] shr 3)
    let s1 = rotr32(w[i - 2], 17) xor rotr32(w[i - 2], 19) xor (w[i - 2] shr 10)
    w[i] = w[i - 16] + s0 + w[i - 7] + s1

  var a = ctx.state[0]
  var b = ctx.state[1]
  var c = ctx.state[2]
  var d = ctx.state[3]
  var e = ctx.state[4]
  var f = ctx.state[5]
  var g = ctx.state[6]
  var h = ctx.state[7]

  for i in 0 ..< 64:
    let S1 = rotr32(e, 6) xor rotr32(e, 11) xor rotr32(e, 25)
    let ch = (e and f) xor ((not e) and g)
    let temp1 = h + S1 + ch + K256[i] + w[i]
    let S0 = rotr32(a, 2) xor rotr32(a, 13) xor rotr32(a, 22)
    let maj = (a and b) xor (a and c) xor (b and c)
    let temp2 = S0 + maj
    h = g; g = f; f = e; e = d + temp1
    d = c; c = b; b = a; a = temp1 + temp2

  ctx.state[0] += a; ctx.state[1] += b; ctx.state[2] += c; ctx.state[3] += d
  ctx.state[4] += e; ctx.state[5] += f; ctx.state[6] += g; ctx.state[7] += h

proc init*(ctx: var Sha256Ctx) =
  ctx.state = [
    0x6a09e667'u32, 0xbb67ae85'u32, 0x3c6ef372'u32, 0xa54ff53a'u32,
    0x510e527f'u32, 0x9b05688c'u32, 0x1f83d9ab'u32, 0x5be0cd19'u32
  ]
  ctx.bitLen = 0
  ctx.bufLen = 0

proc update*(ctx: var Sha256Ctx, data: openArray[byte]) =
  var i = 0
  let n = data.len
  ctx.bitLen += uint64(n) * 8'u64
  while i < n:
    let take = min(64 - ctx.bufLen, n - i)
    for k in 0 ..< take:
      ctx.buf[ctx.bufLen + k] = data[i + k]
    ctx.bufLen += take
    i += take
    if ctx.bufLen == 64:
      sha256Transform(ctx, addr ctx.buf)
      ctx.bufLen = 0

proc final*(ctx: var Sha256Ctx, digest: var array[32, byte]) =
  ctx.buf[ctx.bufLen] = 0x80'u8
  inc ctx.bufLen
  if ctx.bufLen > 56:
    while ctx.bufLen < 64:
      ctx.buf[ctx.bufLen] = 0'u8
      inc ctx.bufLen
    sha256Transform(ctx, addr ctx.buf)
    ctx.bufLen = 0
  while ctx.bufLen < 56:
    ctx.buf[ctx.bufLen] = 0'u8
    inc ctx.bufLen
  let bl = ctx.bitLen
  for k in 0 ..< 8:
    ctx.buf[56 + k] = byte((bl shr (56 - k * 8)) and 0xff'u64)
  sha256Transform(ctx, addr ctx.buf)

  for i in 0 ..< 8:
    let v = ctx.state[i]
    digest[i * 4 + 0] = byte((v shr 24) and 0xff'u32)
    digest[i * 4 + 1] = byte((v shr 16) and 0xff'u32)
    digest[i * 4 + 2] = byte((v shr 8) and 0xff'u32)
    digest[i * 4 + 3] = byte(v and 0xff'u32)

proc sha256Bytes*(data: openArray[byte]): array[32, byte] =
  var ctx: Sha256Ctx
  ctx.init()
  ctx.update(data)
  ctx.final(result)

proc hmacSha256Parts*(key: openArray[byte], p1: openArray[byte], p2: openArray[byte], p3: openArray[byte]): array[32, byte] =
  var kBlock: array[64, byte]
  if key.len > 64:
    let kh = sha256Bytes(key)
    for i in 0 ..< 32: kBlock[i] = kh[i]
  else:
    for i in 0 ..< key.len: kBlock[i] = key[i]

  var ipad: array[64, byte]
  var opad: array[64, byte]
  for i in 0 ..< 64:
    ipad[i] = kBlock[i] xor 0x36'u8
    opad[i] = kBlock[i] xor 0x5c'u8

  var inner: Sha256Ctx
  inner.init()
  inner.update(ipad)
  if p1.len > 0: inner.update(p1)
  if p2.len > 0: inner.update(p2)
  if p3.len > 0: inner.update(p3)
  var innerDigest: array[32, byte]
  inner.final(innerDigest)

  var outer: Sha256Ctx
  outer.init()
  outer.update(opad)
  outer.update(innerDigest)
  outer.final(result)
