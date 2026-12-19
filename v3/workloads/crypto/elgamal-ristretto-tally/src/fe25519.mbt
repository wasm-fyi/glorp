/// Field element in GF(2^255 - 19) using 10-limb radix-2^25.5 representation.
priv struct Fe {
  v : FixedArray[Int64]
}

fn fe_zero() -> Fe {
  { v: FixedArray::make(10, 0L) }
}

fn fe_one() -> Fe {
  let v = FixedArray::make(10, 0L)
  v[0] = 1L
  { v, }
}

fn fe_from_small(x : Int64) -> Fe {
  let v = FixedArray::make(10, 0L)
  v[0] = x
  let f = { v, }
  fe_carry(f)
  f
}

fn fe_add(a : Fe, b : Fe) -> Fe {
  let v = FixedArray::make(10, 0L)
  for i = 0; i < 10; i = i + 1 {
    v[i] = a.v[i] + b.v[i]
  }
  { v, }
}

fn fe_sub(a : Fe, b : Fe) -> Fe {
  let v = FixedArray::make(10, 0L)
  for i = 0; i < 10; i = i + 1 {
    v[i] = a.v[i] - b.v[i]
  }
  { v, }
}

fn fe_neg(a : Fe) -> Fe {
  let v = FixedArray::make(10, 0L)
  for i = 0; i < 10; i = i + 1 {
    v[i] = -a.v[i]
  }
  { v, }
}

fn fe_carry(h : Fe) -> Unit {
  let mut h0 = h.v[0]
  let mut h1 = h.v[1]
  let mut h2 = h.v[2]
  let mut h3 = h.v[3]
  let mut h4 = h.v[4]
  let mut h5 = h.v[5]
  let mut h6 = h.v[6]
  let mut h7 = h.v[7]
  let mut h8 = h.v[8]
  let mut h9 = h.v[9]

  let mut c0 = (h0 + (1L << 25)) >> 26
  h1 = h1 + c0
  h0 = h0 - (c0 << 26)
  let mut c4 = (h4 + (1L << 25)) >> 26
  h5 = h5 + c4
  h4 = h4 - (c4 << 26)
  let c1 = (h1 + (1L << 24)) >> 25
  h2 = h2 + c1
  h1 = h1 - (c1 << 25)
  let c5 = (h5 + (1L << 24)) >> 25
  h6 = h6 + c5
  h5 = h5 - (c5 << 25)
  let c2 = (h2 + (1L << 25)) >> 26
  h3 = h3 + c2
  h2 = h2 - (c2 << 26)
  let c6 = (h6 + (1L << 25)) >> 26
  h7 = h7 + c6
  h6 = h6 - (c6 << 26)
  let c3 = (h3 + (1L << 24)) >> 25
  h4 = h4 + c3
  h3 = h3 - (c3 << 25)
  let c7 = (h7 + (1L << 24)) >> 25
  h8 = h8 + c7
  h7 = h7 - (c7 << 25)
  c4 = (h4 + (1L << 25)) >> 26
  h5 = h5 + c4
  h4 = h4 - (c4 << 26)
  let c8 = (h8 + (1L << 25)) >> 26
  h9 = h9 + c8
  h8 = h8 - (c8 << 26)
  let c9 = (h9 + (1L << 24)) >> 25
  h0 = h0 + c9 * 19L
  h9 = h9 - (c9 << 25)
  c0 = (h0 + (1L << 25)) >> 26
  h1 = h1 + c0
  h0 = h0 - (c0 << 26)

  h.v[0] = h0
  h.v[1] = h1
  h.v[2] = h2
  h.v[3] = h3
  h.v[4] = h4
  h.v[5] = h5
  h.v[6] = h6
  h.v[7] = h7
  h.v[8] = h8
  h.v[9] = h9
}

fn fe_mul(f : Fe, g : Fe) -> Fe {
  let f0 = f.v[0]
  let f1 = f.v[1]
  let f2 = f.v[2]
  let f3 = f.v[3]
  let f4 = f.v[4]
  let f5 = f.v[5]
  let f6 = f.v[6]
  let f7 = f.v[7]
  let f8 = f.v[8]
  let f9 = f.v[9]

  let g0 = g.v[0]
  let g1 = g.v[1]
  let g2 = g.v[2]
  let g3 = g.v[3]
  let g4 = g.v[4]
  let g5 = g.v[5]
  let g6 = g.v[6]
  let g7 = g.v[7]
  let g8 = g.v[8]
  let g9 = g.v[9]

  let g1_19 = 19L * g1
  let g2_19 = 19L * g2
  let g3_19 = 19L * g3
  let g4_19 = 19L * g4
  let g5_19 = 19L * g5
  let g6_19 = 19L * g6
  let g7_19 = 19L * g7
  let g8_19 = 19L * g8
  let g9_19 = 19L * g9

  let f1_2 = 2L * f1
  let f3_2 = 2L * f3
  let f5_2 = 2L * f5
  let f7_2 = 2L * f7
  let f9_2 = 2L * f9

  let v = FixedArray::make(10, 0L)
  v[0] = f0 * g0 + f1_2 * g9_19 + f2 * g8_19 + f3_2 * g7_19 + f4 * g6_19 + f5_2 * g5_19 + f6 * g4_19 + f7_2 * g3_19 + f8 * g2_19 + f9_2 * g1_19
  v[1] = f0 * g1 + f1 * g0 + f2 * g9_19 + f3 * g8_19 + f4 * g7_19 + f5 * g6_19 + f6 * g5_19 + f7 * g4_19 + f8 * g3_19 + f9 * g2_19
  v[2] = f0 * g2 + f1_2 * g1 + f2 * g0 + f3_2 * g9_19 + f4 * g8_19 + f5_2 * g7_19 + f6 * g6_19 + f7_2 * g5_19 + f8 * g4_19 + f9_2 * g3_19
  v[3] = f0 * g3 + f1 * g2 + f2 * g1 + f3 * g0 + f4 * g9_19 + f5 * g8_19 + f6 * g7_19 + f7 * g6_19 + f8 * g5_19 + f9 * g4_19
  v[4] = f0 * g4 + f1_2 * g3 + f2 * g2 + f3_2 * g1 + f4 * g0 + f5_2 * g9_19 + f6 * g8_19 + f7_2 * g7_19 + f8 * g6_19 + f9_2 * g5_19
  v[5] = f0 * g5 + f1 * g4 + f2 * g3 + f3 * g2 + f4 * g1 + f5 * g0 + f6 * g9_19 + f7 * g8_19 + f8 * g7_19 + f9 * g6_19
  v[6] = f0 * g6 + f1_2 * g5 + f2 * g4 + f3_2 * g3 + f4 * g2 + f5_2 * g1 + f6 * g0 + f7_2 * g9_19 + f8 * g8_19 + f9_2 * g7_19
  v[7] = f0 * g7 + f1 * g6 + f2 * g5 + f3 * g4 + f4 * g3 + f5 * g2 + f6 * g1 + f7 * g0 + f8 * g9_19 + f9 * g8_19
  v[8] = f0 * g8 + f1_2 * g7 + f2 * g6 + f3_2 * g5 + f4 * g4 + f5_2 * g3 + f6 * g2 + f7_2 * g1 + f8 * g0 + f9_2 * g9_19
  v[9] = f0 * g9 + f1 * g8 + f2 * g7 + f3 * g6 + f4 * g5 + f5 * g4 + f6 * g3 + f7 * g2 + f8 * g1 + f9 * g0

  let h = { v, }
  fe_carry(h)
  h
}

fn fe_sq(f : Fe) -> Fe {
  fe_mul(f, f)
}

fn fe_sq_n(f : Fe, n : Int) -> Fe {
  let mut r = f
  for i = 0; i < n; i = i + 1 {
    r = fe_sq(r)
  }
  r
}

fn fe_pow22523(z : Fe) -> Fe {
  let mut t0 = fe_sq(z)
  let mut t1 = fe_sq(fe_sq(t0))
  t1 = fe_mul(z, t1)
  t0 = fe_mul(t0, t1)
  t0 = fe_sq(t0)
  t0 = fe_mul(t1, t0)
  t1 = fe_sq_n(t0, 5)
  t0 = fe_mul(t1, t0)
  t1 = fe_sq_n(t0, 10)
  t1 = fe_mul(t1, t0)
  let mut t2 = fe_sq_n(t1, 20)
  t1 = fe_mul(t2, t1)
  t1 = fe_sq_n(t1, 10)
  t0 = fe_mul(t1, t0)
  t1 = fe_sq_n(t0, 50)
  t1 = fe_mul(t1, t0)
  t2 = fe_sq_n(t1, 100)
  t1 = fe_mul(t2, t1)
  t1 = fe_sq_n(t1, 50)
  t0 = fe_mul(t1, t0)
  t0 = fe_sq_n(t0, 2)
  fe_mul(t0, z)
}

fn fe_inv(z : Fe) -> Fe {
  let k = fe_pow22523(z)
  let k8 = fe_sq_n(k, 3)
  let z2 = fe_sq(z)
  let z3 = fe_mul(z2, z)
  fe_mul(k8, z3)
}

fn fe_clone(f : Fe) -> Fe {
  let v = FixedArray::make(10, 0L)
  for i = 0; i < 10; i = i + 1 {
    v[i] = f.v[i]
  }
  { v, }
}

fn fe_to_bytes(h_in : Fe) -> Bytes {
  let h = fe_clone(h_in)
  fe_carry(h)
  fe_carry(h)

  let mut h0 = h.v[0]
  let mut h1 = h.v[1]
  let mut h2 = h.v[2]
  let mut h3 = h.v[3]
  let mut h4 = h.v[4]
  let mut h5 = h.v[5]
  let mut h6 = h.v[6]
  let mut h7 = h.v[7]
  let mut h8 = h.v[8]
  let mut h9 = h.v[9]

  let mut q = (19L * h9 + (1L << 24)) >> 25
  q = (h0 + q) >> 26
  q = (h1 + q) >> 25
  q = (h2 + q) >> 26
  q = (h3 + q) >> 25
  q = (h4 + q) >> 26
  q = (h5 + q) >> 25
  q = (h6 + q) >> 26
  q = (h7 + q) >> 25
  q = (h8 + q) >> 26
  q = (h9 + q) >> 25

  h0 = h0 + 19L * q
  let mut c = h0 >> 26; h1 = h1 + c; h0 = h0 - (c << 26)
  c = h1 >> 25; h2 = h2 + c; h1 = h1 - (c << 25)
  c = h2 >> 26; h3 = h3 + c; h2 = h2 - (c << 26)
  c = h3 >> 25; h4 = h4 + c; h3 = h3 - (c << 25)
  c = h4 >> 26; h5 = h5 + c; h4 = h4 - (c << 26)
  c = h5 >> 25; h6 = h6 + c; h5 = h5 - (c << 25)
  c = h6 >> 26; h7 = h7 + c; h6 = h6 - (c << 26)
  c = h7 >> 25; h8 = h8 + c; h7 = h7 - (c << 25)
  c = h8 >> 26; h9 = h9 + c; h8 = h8 - (c << 26)
  c = h9 >> 25; h9 = h9 - (c << 25)

  if h0 < 0L || h1 < 0L || h2 < 0L || h3 < 0L || h4 < 0L ||
    h5 < 0L || h6 < 0L || h7 < 0L || h8 < 0L || h9 < 0L {
    h0 = h0 + (1L << 26) - 19L
    h1 = h1 + (1L << 25) - 1L
    h2 = h2 + (1L << 26) - 1L
    h3 = h3 + (1L << 25) - 1L
    h4 = h4 + (1L << 26) - 1L
    h5 = h5 + (1L << 25) - 1L
    h6 = h6 + (1L << 26) - 1L
    h7 = h7 + (1L << 25) - 1L
    h8 = h8 + (1L << 26) - 1L
    h9 = h9 + (1L << 25) - 1L
    c = h0 >> 26; h1 = h1 + c; h0 = h0 - (c << 26)
    c = h1 >> 25; h2 = h2 + c; h1 = h1 - (c << 25)
    c = h2 >> 26; h3 = h3 + c; h2 = h2 - (c << 26)
    c = h3 >> 25; h4 = h4 + c; h3 = h3 - (c << 25)
    c = h4 >> 26; h5 = h5 + c; h4 = h4 - (c << 26)
    c = h5 >> 25; h6 = h6 + c; h5 = h5 - (c << 25)
    c = h6 >> 26; h7 = h7 + c; h6 = h6 - (c << 26)
    c = h7 >> 25; h8 = h8 + c; h7 = h7 - (c << 25)
    c = h8 >> 26; h9 = h9 + c; h8 = h8 - (c << 26)
    c = h9 >> 25; h9 = h9 - (c << 25)
  }

  let out = FixedArray::make(32, b'\x00')
  out[0] = (h0 & 0xFFL).to_byte()
  out[1] = ((h0 >> 8) & 0xFFL).to_byte()
  out[2] = ((h0 >> 16) & 0xFFL).to_byte()
  out[3] = (((h0 >> 24) | (h1 << 2)) & 0xFFL).to_byte()
  out[4] = ((h1 >> 6) & 0xFFL).to_byte()
  out[5] = ((h1 >> 14) & 0xFFL).to_byte()
  out[6] = (((h1 >> 22) | (h2 << 3)) & 0xFFL).to_byte()
  out[7] = ((h2 >> 5) & 0xFFL).to_byte()
  out[8] = ((h2 >> 13) & 0xFFL).to_byte()
  out[9] = (((h2 >> 21) | (h3 << 5)) & 0xFFL).to_byte()
  out[10] = ((h3 >> 3) & 0xFFL).to_byte()
  out[11] = ((h3 >> 11) & 0xFFL).to_byte()
  out[12] = (((h3 >> 19) | (h4 << 6)) & 0xFFL).to_byte()
  out[13] = ((h4 >> 2) & 0xFFL).to_byte()
  out[14] = ((h4 >> 10) & 0xFFL).to_byte()
  out[15] = ((h4 >> 18) & 0xFFL).to_byte()
  out[16] = (h5 & 0xFFL).to_byte()
  out[17] = ((h5 >> 8) & 0xFFL).to_byte()
  out[18] = ((h5 >> 16) & 0xFFL).to_byte()
  out[19] = (((h5 >> 24) | (h6 << 1)) & 0xFFL).to_byte()
  out[20] = ((h6 >> 7) & 0xFFL).to_byte()
  out[21] = ((h6 >> 15) & 0xFFL).to_byte()
  out[22] = (((h6 >> 23) | (h7 << 3)) & 0xFFL).to_byte()
  out[23] = ((h7 >> 5) & 0xFFL).to_byte()
  out[24] = ((h7 >> 13) & 0xFFL).to_byte()
  out[25] = (((h7 >> 21) | (h8 << 4)) & 0xFFL).to_byte()
  out[26] = ((h8 >> 4) & 0xFFL).to_byte()
  out[27] = ((h8 >> 12) & 0xFFL).to_byte()
  out[28] = (((h8 >> 20) | (h9 << 6)) & 0xFFL).to_byte()
  out[29] = ((h9 >> 2) & 0xFFL).to_byte()
  out[30] = ((h9 >> 10) & 0xFFL).to_byte()
  out[31] = ((h9 >> 18) & 0xFFL).to_byte()
  Bytes::from_array(out)
}

fn fe_is_neg(f : Fe) -> Bool {
  let b = fe_to_bytes(f)
  (b[0].to_int() & 1) != 0
}

fn fe_is_zero(f : Fe) -> Bool {
  let b = fe_to_bytes(f)
  let mut acc = 0
  for i = 0; i < 32; i = i + 1 {
    acc = acc | b[i].to_int()
  }
  acc == 0
}

fn fe_eq(a : Fe, b : Fe) -> Bool {
  fe_is_zero(fe_sub(a, b))
}

fn fe_abs(f : Fe) -> Fe {
  if fe_is_neg(f) { fe_neg(f) } else { f }
}
