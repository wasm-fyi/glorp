///|
/// High-speed in-place SHA-256 primitives for RFC 8391 XMSS-SHA2_10_256.
let k256 : FixedArray[UInt] = [
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U, 0xab1c5ed5U,
  0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU, 0x9bdc06a7U, 0xc19bf174U,
  0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU, 0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU,
  0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U, 0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U,
  0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU, 0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U,
  0xa2bfe8a1U, 0xa81a664bU, 0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U,
  0x19a4c116U, 0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U, 0xc67178f2U,
]

///|
fn rotr32(x : UInt, n : Int) -> UInt {
  (x >> n) | (x << (32 - n))
}

///|
pub struct Sha256Ctx {
  state : FixedArray[UInt]
  w : FixedArray[UInt]
  buf : FixedArray[Byte]
}

///|
pub fn Sha256Ctx::new() -> Sha256Ctx {
  {
    state: FixedArray::make(8, 0U),
    w: FixedArray::make(64, 0U),
    buf: FixedArray::make(192, b'\x00'),
  }
}

///|
fn Sha256Ctx::reset(self : Sha256Ctx) -> Unit {
  self.state[0] = 0x6a09e667U
  self.state[1] = 0xbb67ae85U
  self.state[2] = 0x3c6ef372U
  self.state[3] = 0xa54ff53aU
  self.state[4] = 0x510e527fU
  self.state[5] = 0x9b05688cU
  self.state[6] = 0x1f83d9abU
  self.state[7] = 0x5be0cd19U
}

///|
fn Sha256Ctx::compress_block(self : Sha256Ctx, off : Int) -> Unit {
  let w = self.w
  let buf = self.buf
  for i = 0; i < 16; i = i + 1 {
    let p = off + i * 4
    w[i] = (buf[p].to_uint() << 24) |
      (buf[p + 1].to_uint() << 16) |
      (buf[p + 2].to_uint() << 8) |
      buf[p + 3].to_uint()
  }
  for i = 16; i < 64; i = i + 1 {
    let w15 = w[i - 15]
    let w2 = w[i - 2]
    let s0 = rotr32(w15, 7) ^ rotr32(w15, 18) ^ (w15 >> 3)
    let s1 = rotr32(w2, 17) ^ rotr32(w2, 19) ^ (w2 >> 10)
    w[i] = w[i - 16] + s0 + w[i - 7] + s1
  }
  let mut a = self.state[0]
  let mut b = self.state[1]
  let mut c = self.state[2]
  let mut d = self.state[3]
  let mut e = self.state[4]
  let mut f = self.state[5]
  let mut g = self.state[6]
  let mut h = self.state[7]
  for i = 0; i < 64; i = i + 1 {
    let s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)
    let ch = (e & f) ^ ((e ^ 0xffffffffU) & g)
    let t1 = h + s1 + ch + k256[i] + w[i]
    let s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)
    let maj = (a & b) ^ (a & c) ^ (b & c)
    let t2 = s0 + maj
    h = g; g = f; f = e; e = d + t1
    d = c; c = b; b = a; a = t1 + t2
  }
  self.state[0] = self.state[0] + a
  self.state[1] = self.state[1] + b
  self.state[2] = self.state[2] + c
  self.state[3] = self.state[3] + d
  self.state[4] = self.state[4] + e
  self.state[5] = self.state[5] + f
  self.state[6] = self.state[6] + g
  self.state[7] = self.state[7] + h
}

///|
/// Hash exactly 96 bytes stored in `self.buf[0..96]` into `out[out_off..out_off+32]`.
pub fn Sha256Ctx::hash96(self : Sha256Ctx, out : FixedArray[Byte], out_off : Int) -> Unit {
  self.reset()
  self.buf[96] = b'\x80'
  for i = 97; i < 126; i = i + 1 {
    self.buf[i] = b'\x00'
  }
  // 96 * 8 = 768 = 0x0300
  self.buf[126] = b'\x03'
  self.buf[127] = b'\x00'
  self.compress_block(0)
  self.compress_block(64)
  for i = 0; i < 8; i = i + 1 {
    let st = self.state[i]
    let p = out_off + i * 4
    out[p] = ((st >> 24) & 0xffU).to_byte()
    out[p + 1] = ((st >> 16) & 0xffU).to_byte()
    out[p + 2] = ((st >> 8) & 0xffU).to_byte()
    out[p + 3] = (st & 0xffU).to_byte()
  }
}

///|
/// Hash exactly 128 bytes stored in `self.buf[0..128]` into `out[out_off..out_off+32]`.
pub fn Sha256Ctx::hash128(self : Sha256Ctx, out : FixedArray[Byte], out_off : Int) -> Unit {
  self.reset()
  self.buf[128] = b'\x80'
  for i = 129; i < 190; i = i + 1 {
    self.buf[i] = b'\x00'
  }
  // 128 * 8 = 1024 = 0x0400
  self.buf[190] = b'\x04'
  self.buf[191] = b'\x00'
  self.compress_block(0)
  self.compress_block(64)
  self.compress_block(128)
  for i = 0; i < 8; i = i + 1 {
    let st = self.state[i]
    let p = out_off + i * 4
    out[p] = ((st >> 24) & 0xffU).to_byte()
    out[p + 1] = ((st >> 16) & 0xffU).to_byte()
    out[p + 2] = ((st >> 8) & 0xffU).to_byte()
    out[p + 3] = (st & 0xffU).to_byte()
  }
}

///|
/// Arbitrary-length SHA-256 into a 32-byte FixedArray.
pub fn sha256_bytes(msg : Array[Byte]) -> FixedArray[Byte] {
  let ctx = Sha256Ctx::new()
  ctx.reset()
  let n = msg.length()
  let bitlen = n.to_uint64() * 8UL
  let pad_len = ((n + 9 + 63) / 64) * 64
  let padded : FixedArray[Byte] = FixedArray::make(pad_len, b'\x00')
  for i = 0; i < n; i = i + 1 {
    padded[i] = msg[i]
  }
  padded[n] = b'\x80'
  for i = 0; i < 8; i = i + 1 {
    padded[pad_len - 8 + i] = ((bitlen >> (56 - i * 8)) & 0xffUL).to_byte()
  }
  let mut off = 0
  while off < pad_len {
    for j = 0; j < 64; j = j + 1 {
      ctx.buf[j] = padded[off + j]
    }
    ctx.compress_block(0)
    off += 64
  }
  let out = FixedArray::make(32, b'\x00')
  for i = 0; i < 8; i = i + 1 {
    let st = ctx.state[i]
    out[i * 4] = ((st >> 24) & 0xffU).to_byte()
    out[i * 4 + 1] = ((st >> 16) & 0xffU).to_byte()
    out[i * 4 + 2] = ((st >> 8) & 0xffU).to_byte()
    out[i * 4 + 3] = (st & 0xffU).to_byte()
  }
  out
}
