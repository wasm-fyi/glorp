{.push checks: off.}

const K256: array[64, uint32] = [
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
    state*: array[8, uint32]
    buf*: array[64, uint8]
    bufLen*: uint32
    totalBytes*: uint64

proc rotr(x, n: uint32): uint32 {.inline.} =
  (x shr n) or (x shl (32'u32 - n))

proc compress(ctx: var Sha256Ctx, blk: ptr uint8) =
  var w: array[64, uint32]
  let p = cast[ptr UncheckedArray[uint8]](blk)
  for i in 0..15:
    let o = i * 4
    w[i] = (uint32(p[o]) shl 24) or (uint32(p[o + 1]) shl 16) or
           (uint32(p[o + 2]) shl 8) or uint32(p[o + 3])
  for i in 16..63:
    let s0 = rotr(w[i - 15], 7) xor rotr(w[i - 15], 18) xor (w[i - 15] shr 3)
    let s1 = rotr(w[i - 2], 17) xor rotr(w[i - 2], 19) xor (w[i - 2] shr 10)
    w[i] = w[i - 16] + s0 + w[i - 7] + s1

  var a = ctx.state[0]
  var b = ctx.state[1]
  var c = ctx.state[2]
  var d = ctx.state[3]
  var e = ctx.state[4]
  var f = ctx.state[5]
  var g = ctx.state[6]
  var h = ctx.state[7]

  for i in 0..63:
    let s1 = rotr(e, 6) xor rotr(e, 11) xor rotr(e, 25)
    let ch = (e and f) xor ((not e) and g)
    let t1 = h + s1 + ch + K256[i] + w[i]
    let s0 = rotr(a, 2) xor rotr(a, 13) xor rotr(a, 22)
    let maj = (a and b) xor (a and c) xor (b and c)
    let t2 = s0 + maj
    h = g; g = f; f = e; e = d + t1
    d = c; c = b; b = a; a = t1 + t2

  ctx.state[0] += a; ctx.state[1] += b; ctx.state[2] += c; ctx.state[3] += d
  ctx.state[4] += e; ctx.state[5] += f; ctx.state[6] += g; ctx.state[7] += h

proc sha256Init*(ctx: var Sha256Ctx) =
  ctx.state = [
    0x6a09e667'u32, 0xbb67ae85'u32, 0x3c6ef372'u32, 0xa54ff53a'u32,
    0x510e527f'u32, 0x9b05688c'u32, 0x1f83d9ab'u32, 0x5be0cd19'u32
  ]
  ctx.bufLen = 0
  ctx.totalBytes = 0

proc sha256Update*(ctx: var Sha256Ctx, data: openArray[uint8]) =
  var i = 0
  ctx.totalBytes += uint64(data.len)
  while i < data.len:
    let space = 64 - int(ctx.bufLen)
    let take = min(space, data.len - i)
    for k in 0..<take:
      ctx.buf[int(ctx.bufLen) + k] = data[i + k]
    ctx.bufLen += uint32(take)
    i += take
    if ctx.bufLen == 64:
      compress(ctx, addr ctx.buf[0])
      ctx.bufLen = 0

proc sha256Final*(ctx: var Sha256Ctx): array[32, uint8] =
  let bitLen = ctx.totalBytes * 8'u64
  var pad = [0x80'u8]
  sha256Update(ctx, pad)
  var zero = [0'u8]
  while ctx.bufLen != 56:
    sha256Update(ctx, zero)
  var lenBytes: array[8, uint8]
  for i in 0..7:
    lenBytes[i] = uint8((bitLen shr (56 - 8 * i)) and 0xff'u64)
  for k in 0..7:
    ctx.buf[56 + k] = lenBytes[k]
  compress(ctx, addr ctx.buf[0])
  var outb: array[32, uint8]
  for i in 0..7:
    let w = ctx.state[i]
    outb[i * 4 + 0] = uint8((w shr 24) and 0xff'u32)
    outb[i * 4 + 1] = uint8((w shr 16) and 0xff'u32)
    outb[i * 4 + 2] = uint8((w shr 8) and 0xff'u32)
    outb[i * 4 + 3] = uint8(w and 0xff'u32)
  return outb

proc taggedHash*(tag: string, msg: openArray[uint8]): array[32, uint8] =
  var ctx: Sha256Ctx
  sha256Init(ctx)
  var tagBytes: array[32, uint8]
  for i in 0..<tag.len:
    tagBytes[i] = uint8(tag[i])
  sha256Update(ctx, tagBytes.toOpenArray(0, tag.len - 1))
  let th = sha256Final(ctx)

  sha256Init(ctx)
  sha256Update(ctx, th)
  sha256Update(ctx, th)
  sha256Update(ctx, msg)
  return sha256Final(ctx)
