///|
let k512 : FixedArray[UInt64] = [
  0x428a2f98d728ae22UL, 0x7137449123ef65cdUL, 0xb5c0fbcfec4d3b2fUL, 0xe9b5dba58189dbbcUL,
  0x3956c25bf348b538UL, 0x59f111f1b605d019UL, 0x923f82a4af194f9bUL, 0xab1c5ed5da6d8118UL,
  0xd807aa98a3030242UL, 0x12835b0145706fbeUL, 0x243185be4ee4b28cUL, 0x550c7dc3d5ffb4e2UL,
  0x72be5d74f27b896fUL, 0x80deb1fe3b1696b1UL, 0x9bdc06a725c71235UL, 0xc19bf174cf692694UL,
  0xe49b69c19ef14ad2UL, 0xefbe4786384f25e3UL, 0x0fc19dc68b8cd5b5UL, 0x240ca1cc77ac9c65UL,
  0x2de92c6f592b0275UL, 0x4a7484aa6ea6e483UL, 0x5cb0a9dcbd41fbd4UL, 0x76f988da831153b5UL,
  0x983e5152ee66dfabUL, 0xa831c66d2db43210UL, 0xb00327c898fb213fUL, 0xbf597fc7beef0ee4UL,
  0xc6e00bf33da88fc2UL, 0xd5a79147930aa725UL, 0x06ca6351e003826fUL, 0x142929670a0e6e70UL,
  0x27b70a8546d22ffcUL, 0x2e1b21385c26c926UL, 0x4d2c6dfc5ac42aedUL, 0x53380d139d95b3dfUL,
  0x650a73548baf63deUL, 0x766a0abb3c77b2a8UL, 0x81c2c92e47edaee6UL, 0x92722c851482353bUL,
  0xa2bfe8a14cf10364UL, 0xa81a664bbc423001UL, 0xc24b8b70d0f89791UL, 0xc76c51a30654be30UL,
  0xd192e819d6ef5218UL, 0xd69906245565a910UL, 0xf40e35855771202aUL, 0x106aa07032bbd1b8UL,
  0x19a4c116b8d2d0c8UL, 0x1e376c085141ab53UL, 0x2748774cdf8eeb99UL, 0x34b0bcb5e19b48a8UL,
  0x391c0cb3c5c95a63UL, 0x4ed8aa4ae3418acbUL, 0x5b9cca4f7763e373UL, 0x682e6ff3d6b2b8a3UL,
  0x748f82ee5defb2fcUL, 0x78a5636f43172f60UL, 0x84c87814a1f0ab72UL, 0x8cc702081a6439ecUL,
  0x90befffa23631e28UL, 0xa4506cebde82bde9UL, 0xbef9a3f7b2c67915UL, 0xc67178f2e372532bUL,
  0xca273eceea26619cUL, 0xd186b8c721c0c207UL, 0xeada7dd6cde0eb1eUL, 0xf57d4f7fee6ed178UL,
  0x06f067aa72176fbaUL, 0x0a637dc5a2c898a6UL, 0x113f9804bef90daeUL, 0x1b710b35131c471bUL,
  0x28db77f523047d84UL, 0x32caab7b40c72493UL, 0x3c9ebe0a15c9bebcUL, 0x431d67c49c100d4cUL,
  0x4cc5d4becb3e42b6UL, 0x597f299cfc657e2aUL, 0x5fcb6fab3ad6faecUL, 0x6c44198c4a475817UL,
]

///|
fn rotr64(x : UInt64, n : Int) -> UInt64 {
  (x >> n) | (x << (64 - n))
}

///|
pub fn sha512(msg : Array[Byte]) -> Array[Byte] {
  let state : FixedArray[UInt64] = [
    0x6a09e667f3bcc908UL, 0xbb67ae8584caa73bUL, 0x3c6ef372fe94f82bUL, 0xa54ff53a5f1d36f1UL,
    0x510e527fade682d1UL, 0x9b05688c2b3e6c1fUL, 0x1f83d9abfb41bd6bUL, 0x5be0cd19137e2179UL,
  ]
  let n = msg.length()
  let bitlen = n.to_uint64() * 8UL
  let pad_len = ((n + 17 + 127) / 128) * 128
  let padded : FixedArray[Byte] = FixedArray::make(pad_len, b'\x00')
  for i = 0; i < n; i = i + 1 {
    padded[i] = msg[i]
  }
  padded[n] = b'\x80'
  for i = 0; i < 8; i = i + 1 {
    padded[pad_len - 8 + i] = ((bitlen >> (56 - i * 8)) & 0xffUL).to_byte()
  }
  let w : FixedArray[UInt64] = FixedArray::make(80, 0UL)
  let mut off = 0
  while off < pad_len {
    for i = 0; i < 16; i = i + 1 {
      let mut v = 0UL
      for j = 0; j < 8; j = j + 1 {
        v = (v << 8) | padded[off + i * 8 + j].to_uint64()
      }
      w[i] = v
    }
    for i = 16; i < 80; i = i + 1 {
      let s0 = rotr64(w[i - 15], 1) ^ rotr64(w[i - 15], 8) ^ (w[i - 15] >> 7)
      let s1 = rotr64(w[i - 2], 19) ^ rotr64(w[i - 2], 61) ^ (w[i - 2] >> 6)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    }
    let mut a = state[0]
    let mut b = state[1]
    let mut c = state[2]
    let mut d = state[3]
    let mut e = state[4]
    let mut f = state[5]
    let mut g = state[6]
    let mut h = state[7]
    for i = 0; i < 80; i = i + 1 {
      let s1 = rotr64(e, 14) ^ rotr64(e, 18) ^ rotr64(e, 41)
      let ch = (e & f) ^ ((e ^ 0xffffffffffffffffUL) & g)
      let t1 = h + s1 + ch + k512[i] + w[i]
      let s0 = rotr64(a, 28) ^ rotr64(a, 34) ^ rotr64(a, 39)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let t2 = s0 + maj
      h = g
      g = f
      f = e
      e = d + t1
      d = c
      c = b
      b = a
      a = t1 + t2
    }
    state[0] = state[0] + a
    state[1] = state[1] + b
    state[2] = state[2] + c
    state[3] = state[3] + d
    state[4] = state[4] + e
    state[5] = state[5] + f
    state[6] = state[6] + g
    state[7] = state[7] + h
    off = off + 128
  }
  let out : Array[Byte] = Array::make(64, b'\x00')
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 8; j = j + 1 {
      out[i * 8 + j] = ((state[i] >> (56 - j * 8)) & 0xffUL).to_byte()
    }
  }
  out
}

///|
let fe_d : FixedArray[Int64] = [
  56195235L, 13857412L, 51736253L, 6949390L, 114729L,
  24766616L, 60832955L, 30306712L, 48412415L, 21499315L,
]

///|
let fe_2d : FixedArray[Int64] = [
  45281625L, 27714825L, 36363642L, 13898781L, 229458L,
  15978800L, 54557047L, 27058993L, 29715967L, 9444199L,
]

///|
let fe_sqrtm1 : FixedArray[Int64] = [
  34513072L, 25610706L, 9377949L, 3500415L, 12389472L,
  33281959L, 41962654L, 31548777L, 326685L, 11406482L,
]

///|
fn fe_zero() -> FixedArray[Int64] { FixedArray::make(10, 0L) }

///|
fn fe_one() -> FixedArray[Int64] { let h = fe_zero(); h[0] = 1L; h }

///|
fn fe_copy(f : FixedArray[Int64]) -> FixedArray[Int64] {
  let h = fe_zero()
  for i = 0; i < 10; i = i + 1 { h[i] = f[i] }
  h
}

///|
fn fe_add(f : FixedArray[Int64], g : FixedArray[Int64]) -> FixedArray[Int64] {
  let h = fe_zero()
  for i = 0; i < 10; i = i + 1 { h[i] = f[i] + g[i] }
  h
}

///|
fn fe_sub(f : FixedArray[Int64], g : FixedArray[Int64]) -> FixedArray[Int64] {
  let h = fe_zero()
  for i = 0; i < 10; i = i + 1 { h[i] = f[i] - g[i] }
  h
}

///|
fn fe_neg(f : FixedArray[Int64]) -> FixedArray[Int64] {
  let h = fe_zero()
  for i = 0; i < 10; i = i + 1 { h[i] = -f[i] }
  h
}

///|
fn fe_carry(h : FixedArray[Int64]) -> Unit {
  let mut h0 = h[0]; let mut h1 = h[1]; let mut h2 = h[2]; let mut h3 = h[3]; let mut h4 = h[4]
  let mut h5 = h[5]; let mut h6 = h[6]; let mut h7 = h[7]; let mut h8 = h[8]; let mut h9 = h[9]
  let c0 = (h0 + (1L << 25)) >> 26; h1 += c0; h0 -= c0 << 26
  let c4 = (h4 + (1L << 25)) >> 26; h5 += c4; h4 -= c4 << 26
  let c1 = (h1 + (1L << 24)) >> 25; h2 += c1; h1 -= c1 << 25
  let c5 = (h5 + (1L << 24)) >> 25; h6 += c5; h5 -= c5 << 25
  let c2 = (h2 + (1L << 25)) >> 26; h3 += c2; h2 -= c2 << 26
  let c6 = (h6 + (1L << 25)) >> 26; h7 += c6; h6 -= c6 << 26
  let c3 = (h3 + (1L << 24)) >> 25; h4 += c3; h3 -= c3 << 25
  let c7 = (h7 + (1L << 24)) >> 25; h8 += c7; h7 -= c7 << 25
  let c8 = (h8 + (1L << 25)) >> 26; h9 += c8; h8 -= c8 << 26
  let c9 = (h9 + (1L << 24)) >> 25; h0 += c9 * 19L; h9 -= c9 << 25
  let c0b = (h0 + (1L << 25)) >> 26; h1 += c0b; h0 -= c0b << 26
  h[0] = h0; h[1] = h1; h[2] = h2; h[3] = h3; h[4] = h4
  h[5] = h5; h[6] = h6; h[7] = h7; h[8] = h8; h[9] = h9
}

///|
fn fe_mul(f : FixedArray[Int64], g : FixedArray[Int64]) -> FixedArray[Int64] {
  let f0 = f[0]; let f1 = f[1]; let f2 = f[2]; let f3 = f[3]; let f4 = f[4]
  let f5 = f[5]; let f6 = f[6]; let f7 = f[7]; let f8 = f[8]; let f9 = f[9]
  let g0 = g[0]; let g1 = g[1]; let g2 = g[2]; let g3 = g[3]; let g4 = g[4]
  let g5 = g[5]; let g6 = g[6]; let g7 = g[7]; let g8 = g[8]; let g9 = g[9]
  let g1_19 = 19L * g1; let g2_19 = 19L * g2; let g3_19 = 19L * g3; let g4_19 = 19L * g4
  let g5_19 = 19L * g5; let g6_19 = 19L * g6; let g7_19 = 19L * g7; let g8_19 = 19L * g8; let g9_19 = 19L * g9
  let f1_2 = 2L * f1; let f3_2 = 2L * f3; let f5_2 = 2L * f5; let f7_2 = 2L * f7; let f9_2 = 2L * f9
  let h = fe_zero()
  h[0] = f0*g0 + f1_2*g9_19 + f2*g8_19 + f3_2*g7_19 + f4*g6_19 + f5_2*g5_19 + f6*g4_19 + f7_2*g3_19 + f8*g2_19 + f9_2*g1_19
  h[1] = f0*g1 + f1*g0      + f2*g9_19 + f3*g8_19   + f4*g7_19 + f5*g6_19   + f6*g5_19 + f7*g4_19   + f8*g3_19 + f9*g2_19
  h[2] = f0*g2 + f1_2*g1    + f2*g0    + f3_2*g9_19 + f4*g8_19 + f5_2*g7_19 + f6*g6_19 + f7_2*g5_19 + f8*g4_19 + f9_2*g3_19
  h[3] = f0*g3 + f1*g2      + f2*g1    + f3*g0      + f4*g9_19 + f5*g8_19   + f6*g7_19 + f7*g6_19   + f8*g5_19 + f9*g4_19
  h[4] = f0*g4 + f1_2*g3    + f2*g2    + f3_2*g1    + f4*g0    + f5_2*g9_19 + f6*g8_19 + f7_2*g7_19 + f8*g6_19 + f9_2*g5_19
  h[5] = f0*g5 + f1*g4      + f2*g3    + f3*g2      + f4*g1    + f5*g0      + f6*g9_19 + f7*g8_19   + f8*g7_19 + f9*g6_19
  h[6] = f0*g6 + f1_2*g5    + f2*g4    + f3_2*g3    + f4*g2    + f5_2*g1    + f6*g0    + f7_2*g9_19 + f8*g8_19 + f9_2*g7_19
  h[7] = f0*g7 + f1*g6      + f2*g5    + f3*g4      + f4*g3    + f5*g2      + f6*g1    + f7*g0      + f8*g9_19 + f9*g8_19
  h[8] = f0*g8 + f1_2*g7    + f2*g6    + f3_2*g5    + f4*g4    + f5_2*g3    + f6*g2    + f7_2*g1    + f8*g0    + f9_2*g9_19
  h[9] = f0*g9 + f1*g8      + f2*g7    + f3*g6      + f4*g5    + f5*g4      + f6*g3    + f7*g2      + f8*g1    + f9*g0
  fe_carry(h)
  fe_carry(h)
  h
}

///|
fn fe_sq(f : FixedArray[Int64]) -> FixedArray[Int64] { fe_mul(f, f) }

///|
fn fe_sq2(f : FixedArray[Int64]) -> FixedArray[Int64] { let s = fe_sq(f); fe_add(s, s) }

///|
fn load4_le(s : Array[Byte], off : Int) -> Int64 {
  s[off].to_int64() | (s[off + 1].to_int64() << 8) | (s[off + 2].to_int64() << 16) | (s[off + 3].to_int64() << 24)
}

///|
fn load3_le(s : Array[Byte], off : Int) -> Int64 {
  s[off].to_int64() | (s[off + 1].to_int64() << 8) | (s[off + 2].to_int64() << 16)
}

///|
fn fe_frombytes(s : Array[Byte]) -> FixedArray[Int64] {
  let h : FixedArray[Int64] = [
    load4_le(s, 0),
    load3_le(s, 4) << 6,
    load3_le(s, 7) << 5,
    load3_le(s, 10) << 3,
    load3_le(s, 13) << 2,
    load4_le(s, 16),
    load3_le(s, 20) << 7,
    load3_le(s, 23) << 5,
    load3_le(s, 26) << 4,
    (load3_le(s, 29) & 0x7fffffL) << 2,
  ]
  fe_carry(h)
  h
}

///|
fn fe_tobytes(h : FixedArray[Int64]) -> Array[Byte] {
  let t = fe_copy(h)
  fe_carry(t)
  fe_carry(t)
  let mut h0 = t[0]; let mut h1 = t[1]; let mut h2 = t[2]; let mut h3 = t[3]; let mut h4 = t[4]
  let mut h5 = t[5]; let mut h6 = t[6]; let mut h7 = t[7]; let mut h8 = t[8]; let mut h9 = t[9]
  let mut q = (19L * h9 + (1L << 24)) >> 25
  q = (h0 + q) >> 26; q = (h1 + q) >> 25; q = (h2 + q) >> 26; q = (h3 + q) >> 25; q = (h4 + q) >> 26
  q = (h5 + q) >> 25; q = (h6 + q) >> 26; q = (h7 + q) >> 25; q = (h8 + q) >> 26; q = (h9 + q) >> 25
  h0 += 19L * q
  let c0 = h0 >> 26; h1 += c0; h0 -= c0 << 26
  let c1 = h1 >> 25; h2 += c1; h1 -= c1 << 25
  let c2 = h2 >> 26; h3 += c2; h2 -= c2 << 26
  let c3 = h3 >> 25; h4 += c3; h3 -= c3 << 25
  let c4 = h4 >> 26; h5 += c4; h4 -= c4 << 26
  let c5 = h5 >> 25; h6 += c5; h5 -= c5 << 25
  let c6 = h6 >> 26; h7 += c6; h6 -= c6 << 26
  let c7 = h7 >> 25; h8 += c7; h7 -= c7 << 25
  let c8 = h8 >> 26; h9 += c8; h8 -= c8 << 26
  h9 -= (h9 >> 25) << 25
  let s = Array::make(32, b'\x00')
  s[0] = (h0 & 0xffL).to_byte(); s[1] = ((h0 >> 8) & 0xffL).to_byte(); s[2] = ((h0 >> 16) & 0xffL).to_byte()
  s[3] = (((h0 >> 24) | (h1 << 2)) & 0xffL).to_byte(); s[4] = ((h1 >> 6) & 0xffL).to_byte(); s[5] = ((h1 >> 14) & 0xffL).to_byte()
  s[6] = (((h1 >> 22) | (h2 << 3)) & 0xffL).to_byte(); s[7] = ((h2 >> 5) & 0xffL).to_byte(); s[8] = ((h2 >> 13) & 0xffL).to_byte()
  s[9] = (((h2 >> 21) | (h3 << 5)) & 0xffL).to_byte(); s[10] = ((h3 >> 3) & 0xffL).to_byte(); s[11] = ((h3 >> 11) & 0xffL).to_byte()
  s[12] = (((h3 >> 19) | (h4 << 6)) & 0xffL).to_byte(); s[13] = ((h4 >> 2) & 0xffL).to_byte(); s[14] = ((h4 >> 10) & 0xffL).to_byte()
  s[15] = ((h4 >> 18) & 0xffL).to_byte(); s[16] = (h5 & 0xffL).to_byte(); s[17] = ((h5 >> 8) & 0xffL).to_byte()
  s[18] = ((h5 >> 16) & 0xffL).to_byte(); s[19] = (((h5 >> 24) | (h6 << 1)) & 0xffL).to_byte(); s[20] = ((h6 >> 7) & 0xffL).to_byte()
  s[21] = ((h6 >> 15) & 0xffL).to_byte(); s[22] = (((h6 >> 23) | (h7 << 3)) & 0xffL).to_byte(); s[23] = ((h7 >> 5) & 0xffL).to_byte()
  s[24] = ((h7 >> 13) & 0xffL).to_byte(); s[25] = (((h7 >> 21) | (h8 << 4)) & 0xffL).to_byte(); s[26] = ((h8 >> 4) & 0xffL).to_byte()
  s[27] = ((h8 >> 12) & 0xffL).to_byte(); s[28] = (((h8 >> 20) | (h9 << 6)) & 0xffL).to_byte(); s[29] = ((h9 >> 2) & 0xffL).to_byte()
  s[30] = ((h9 >> 10) & 0xffL).to_byte(); s[31] = ((h9 >> 18) & 0xffL).to_byte()
  s
}

///|
fn fe_isnonzero(f : FixedArray[Int64]) -> Bool {
  let b = fe_tobytes(f)
  let mut acc = 0
  for i = 0; i < 32; i = i + 1 { acc = acc | b[i].to_int() }
  acc != 0
}

///|
fn fe_isnegative(f : FixedArray[Int64]) -> Bool { (fe_tobytes(f)[0].to_int() & 1) != 0 }

///|
fn fe_invert(z : FixedArray[Int64]) -> FixedArray[Int64] {
  let mut t0 = fe_sq(z)
  let mut t1 = fe_sq(fe_sq(t0))
  t1 = fe_mul(z, t1); t0 = fe_mul(t0, t1)
  let mut t2 = fe_sq(t0); t1 = fe_mul(t1, t2); t2 = fe_sq(t1)
  for i = 1; i < 5; i = i + 1 { t2 = fe_sq(t2) }
  t1 = fe_mul(t2, t1); t2 = fe_sq(t1)
  for i = 1; i < 10; i = i + 1 { t2 = fe_sq(t2) }
  t2 = fe_mul(t2, t1); let mut t3 = fe_sq(t2)
  for i = 1; i < 20; i = i + 1 { t3 = fe_sq(t3) }
  t2 = fe_mul(t3, t2); t2 = fe_sq(t2)
  for i = 1; i < 10; i = i + 1 { t2 = fe_sq(t2) }
  t1 = fe_mul(t2, t1); t2 = fe_sq(t1)
  for i = 1; i < 50; i = i + 1 { t2 = fe_sq(t2) }
  t2 = fe_mul(t2, t1); t3 = fe_sq(t2)
  for i = 1; i < 100; i = i + 1 { t3 = fe_sq(t3) }
  t2 = fe_mul(t3, t2); t2 = fe_sq(t2)
  for i = 1; i < 50; i = i + 1 { t2 = fe_sq(t2) }
  t1 = fe_mul(t2, t1); t1 = fe_sq(t1)
  for i = 1; i < 5; i = i + 1 { t1 = fe_sq(t1) }
  fe_mul(t1, t0)
}

///|
fn fe_pow22523(z : FixedArray[Int64]) -> FixedArray[Int64] {
  let mut t0 = fe_sq(z)
  let mut t1 = fe_sq(fe_sq(t0))
  t1 = fe_mul(z, t1); t0 = fe_mul(t0, t1); t0 = fe_sq(t0); t0 = fe_mul(t1, t0); t1 = fe_sq(t0)
  for i = 1; i < 5; i = i + 1 { t1 = fe_sq(t1) }
  t0 = fe_mul(t1, t0); t1 = fe_sq(t0)
  for i = 1; i < 10; i = i + 1 { t1 = fe_sq(t1) }
  t1 = fe_mul(t1, t0); let mut t2 = fe_sq(t1)
  for i = 1; i < 20; i = i + 1 { t2 = fe_sq(t2) }
  t1 = fe_mul(t2, t1); t1 = fe_sq(t1)
  for i = 1; i < 10; i = i + 1 { t1 = fe_sq(t1) }
  t0 = fe_mul(t1, t0); t1 = fe_sq(t0)
  for i = 1; i < 50; i = i + 1 { t1 = fe_sq(t1) }
  t1 = fe_mul(t1, t0); t2 = fe_sq(t1)
  for i = 1; i < 100; i = i + 1 { t2 = fe_sq(t2) }
  t1 = fe_mul(t2, t1); t1 = fe_sq(t1)
  for i = 1; i < 50; i = i + 1 { t1 = fe_sq(t1) }
  t0 = fe_mul(t1, t0); t0 = fe_sq(fe_sq(t0))
  fe_mul(t0, z)
}

///|
pub struct GeP3 {
  x : FixedArray[Int64]
  y : FixedArray[Int64]
  z : FixedArray[Int64]
  t : FixedArray[Int64]
}

///|
fn ge_zero() -> GeP3 { { x: fe_zero(), y: fe_one(), z: fe_one(), t: fe_zero() } }

///|
fn ge_base() -> GeP3 {
  let b : Array[Byte] = [
    b'\x58', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66',
    b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66',
    b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66',
    b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66', b'\x66',
  ]
  match ge_frombytes(b) { Some(p) => p; None => ge_zero() }
}

///|
fn ge_add(p : GeP3, q : GeP3) -> GeP3 {
  let ymx1 = fe_sub(p.y, p.x); let ypx1 = fe_add(p.y, p.x)
  let ymx2 = fe_sub(q.y, q.x); let ypx2 = fe_add(q.y, q.x)
  let a = fe_mul(ymx1, ymx2); let b = fe_mul(ypx1, ypx2)
  let c = fe_mul(fe_mul(p.t, q.t), fe_2d)
  let pzqz = fe_mul(p.z, q.z); let d = fe_add(pzqz, pzqz)
  let e = fe_sub(b, a); let f = fe_sub(d, c); let g = fe_add(d, c); let h = fe_add(b, a)
  { x: fe_mul(e, f), y: fe_mul(g, h), z: fe_mul(f, g), t: fe_mul(e, h) }
}

///|
fn ge_dbl(p : GeP3) -> GeP3 {
  let a = fe_sq(p.x); let b = fe_sq(p.y); let c = fe_sq2(p.z); let d = fe_neg(a)
  let e = fe_sub(fe_sub(fe_sq(fe_add(p.x, p.y)), a), b)
  let g = fe_add(d, b); let f = fe_sub(g, c); let h = fe_sub(d, b)
  { x: fe_mul(e, f), y: fe_mul(g, h), z: fe_mul(f, g), t: fe_mul(e, h) }
}

///|
fn ge_scalarmult(s : Array[Byte], p : GeP3) -> GeP3 {
  let mut acc = ge_zero()
  let mut bi = 31
  while bi >= 0 {
    let bv = s[bi].to_int()
    let mut bit = 7
    while bit >= 0 {
      acc = ge_dbl(acc)
      if ((bv >> bit) & 1) != 0 { acc = ge_add(acc, p) }
      bit -= 1
    }
    bi -= 1
  }
  acc
}

///|
fn ge_frombytes(s : Array[Byte]) -> GeP3? {
  let y = fe_frombytes(s)
  let canon = fe_tobytes(y)
  for i = 0; i < 31; i = i + 1 { if canon[i] != s[i] { return None } }
  if (canon[31].to_int() & 0x7f) != (s[31].to_int() & 0x7f) { return None }
  let z = fe_one(); let y2 = fe_sq(y); let u = fe_sub(y2, z); let v = fe_add(fe_mul(y2, fe_d), z)
  let v3 = fe_mul(fe_sq(v), v); let v7 = fe_mul(fe_sq(v3), v)
  let mut x = fe_mul(fe_mul(fe_pow22523(fe_mul(u, v7)), u), v3)
  if fe_isnonzero(fe_sub(fe_mul(fe_sq(x), v), u)) {
    x = fe_mul(x, fe_sqrtm1)
    if fe_isnonzero(fe_sub(fe_mul(fe_sq(x), v), u)) { return None }
  }
  let sign = (s[31].to_int() >> 7) & 1
  if !fe_isnonzero(x) && sign == 1 { return None }
  if (if fe_isnegative(x) { 1 } else { 0 }) != sign { x = fe_neg(x) }
  Some({ x, y, z, t: fe_mul(x, y) })
}

///|
fn ge_tobytes(p : GeP3) -> Array[Byte] {
  let recip = fe_invert(p.z)
  let x = fe_mul(p.x, recip); let y = fe_mul(p.y, recip)
  let s = fe_tobytes(y)
  if fe_isnegative(x) { s[31] = (s[31].to_int() | 0x80).to_byte() }
  s
}

///|
fn ed25519_order_l() -> @bigint.BigInt {
  (@bigint.BigInt::from_int(1) << 252) +
  (@bigint.BigInt::from_int64(0x14def9dea2f79cd6L) << 64) +
  @bigint.BigInt::from_uint64(0x5812631a5cf5d3edUL)
}

///|
fn bytes_to_bigint_le(b : Array[Byte]) -> @bigint.BigInt {
  let mut acc = @bigint.BigInt::from_int(0)
  let mut i = b.length() - 1
  while i >= 0 { acc = (acc << 8) + @bigint.BigInt::from_int(b[i].to_int()); i -= 1 }
  acc
}

///|
fn bigint_to_bytes32_le(x : @bigint.BigInt) -> Array[Byte] {
  let out = Array::make(32, b'\x00')
  let mut v = x
  let mask = @bigint.BigInt::from_int(0xff)
  for i = 0; i < 32; i = i + 1 { out[i] = (v & mask).to_int().to_byte(); v = v >> 8 }
  out
}

///|
pub fn ed25519_pubkey(seed : Array[Byte]) -> Array[Byte] {
  let h = sha512(seed)
  let a = Array::make(32, b'\x00')
  for i = 0; i < 32; i = i + 1 { a[i] = h[i] }
  a[0] = (a[0].to_int() & 248).to_byte()
  a[31] = ((a[31].to_int() & 63) | 64).to_byte()
  ge_tobytes(ge_scalarmult(a, ge_base()))
}

///|
pub fn ed25519_sign(seed : Array[Byte], msg : Array[Byte]) -> Array[Byte] {
  let h = sha512(seed)
  let a = Array::make(32, b'\x00')
  for i = 0; i < 32; i = i + 1 { a[i] = h[i] }
  a[0] = (a[0].to_int() & 248).to_byte()
  a[31] = ((a[31].to_int() & 63) | 64).to_byte()
  let pk = ge_tobytes(ge_scalarmult(a, ge_base()))
  let r_in : Array[Byte] = []
  for i = 32; i < 64; i = i + 1 { r_in.push(h[i]) }
  for i = 0; i < msg.length(); i = i + 1 { r_in.push(msg[i]) }
  let l = ed25519_order_l()
  let r_big = bytes_to_bigint_le(sha512(r_in)) % l
  let cap_r = ge_tobytes(ge_scalarmult(bigint_to_bytes32_le(r_big), ge_base()))
  let k_in : Array[Byte] = []
  for i = 0; i < 32; i = i + 1 { k_in.push(cap_r[i]) }
  for i = 0; i < 32; i = i + 1 { k_in.push(pk[i]) }
  for i = 0; i < msg.length(); i = i + 1 { k_in.push(msg[i]) }
  let k_big = bytes_to_bigint_le(sha512(k_in)) % l
  let s_bytes = bigint_to_bytes32_le((r_big + k_big * bytes_to_bigint_le(a)) % l)
  let sig = Array::make(64, b'\x00')
  for i = 0; i < 32; i = i + 1 { sig[i] = cap_r[i]; sig[32 + i] = s_bytes[i] }
  sig
}

///|
pub fn ed25519_verify(pk : Array[Byte], sig : Array[Byte], msg : Array[Byte]) -> Bool {
  if pk.length() != 32 || sig.length() != 64 { return false }
  let pt_a = match ge_frombytes(pk) { Some(p) => p; None => return false }
  let r_bytes = Array::make(32, b'\x00')
  let s_bytes = Array::make(32, b'\x00')
  for i = 0; i < 32; i = i + 1 { r_bytes[i] = sig[i]; s_bytes[i] = sig[32 + i] }
  let pt_r = match ge_frombytes(r_bytes) { Some(p) => p; None => return false }
  let l = ed25519_order_l()
  if bytes_to_bigint_le(s_bytes) >= l { return false }
  let k_in : Array[Byte] = []
  for i = 0; i < 32; i = i + 1 { k_in.push(r_bytes[i]) }
  for i = 0; i < 32; i = i + 1 { k_in.push(pk[i]) }
  for i = 0; i < msg.length(); i = i + 1 { k_in.push(msg[i]) }
  let k_bytes = bigint_to_bytes32_le(bytes_to_bigint_le(sha512(k_in)) % l)
  let lhs = ge_scalarmult(s_bytes, ge_base())
  let rhs = ge_add(pt_r, ge_scalarmult(k_bytes, pt_a))
  let b1 = ge_tobytes(ge_dbl(ge_dbl(ge_dbl(lhs))))
  let b2 = ge_tobytes(ge_dbl(ge_dbl(ge_dbl(rhs))))
  for i = 0; i < 32; i = i + 1 { if b1[i] != b2[i] { return false } }
  true
}
