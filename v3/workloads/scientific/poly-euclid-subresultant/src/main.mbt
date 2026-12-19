///| Benchmark driver for Subresultant PRS GCD & Sturm real root engine.

fn fnv64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_bigint(h0 : UInt64, x : @bigint.BigInt) -> UInt64 {
  let z = bi_zero()
  let mut h = fnv64(h0, if x < z { 1UL } else { 0UL })
  let ax = bi_abs(x)
  let mask = @bigint.BigInt::from_uint64(0xFFFFFFFFUL)
  let mut cur = ax
  while !cur.is_zero() {
    let limb = (cur & mask).to_uint64()
    h = fnv64(h, limb)
    cur = cur >> 32
  }
  h
}

fn hash_poly(h0 : UInt64, p : ZPoly) -> UInt64 {
  let mut h = fnv64(h0, p.coeffs.length().to_uint64())
  for i = 0; i < p.coeffs.length(); i = i + 1 {
    h = hash_bigint(h, p.coeffs[i])
  }
  h
}

///| Builds Chebyshev polynomial T_n(x) via T_0=1, T_1=x, T_k = 2x T_{k-1} - T_{k-2}
fn chebyshev_t(n : Int) -> ZPoly {
  if n == 0 {
    return ZPoly::from_ints([1])
  }
  if n == 1 {
    return ZPoly::from_ints([0, 1])
  }
  let two_x = ZPoly::from_ints([0, 2])
  let mut t0 = ZPoly::from_ints([1])
  let mut t1 = ZPoly::from_ints([0, 1])
  for k = 2; k <= n; k = k + 1 {
    let t2 = two_x.mul(t1).sub(t0)
    t0 = t1
    t1 = t2
  }
  t1
}

///| Builds scaled Legendre polynomial 2^n * P_n(x) in Z[x]
fn legendre_scaled(n : Int) -> ZPoly {
  if n == 0 {
    return ZPoly::from_ints([1])
  }
  if n == 1 {
    return ZPoly::from_ints([0, 2])
  }
  let x_poly = ZPoly::from_ints([0, 1])
  let mut p0 = ZPoly::from_ints([1])
  let mut p1 = ZPoly::from_ints([0, 2])
  for k = 2; k <= n; k = k + 1 {
    let a = @bigint.BigInt::from_int(2 * (2 * k - 1))
    let b = @bigint.BigInt::from_int(4 * (k - 1))
    let c = @bigint.BigInt::from_int(k)
    // k * (2^k P_k) = 2*(2k-1) x (2^(k-1) P_{k-1}) - 4*(k-1) (2^(k-2) P_{k-2})
    let rhs = x_poly.mul(p1).scale(a).sub(p0.scale(b))
    p0 = p1
    p1 = rhs.div_exact_scalar(c)
  }
  p1
}

fn verify_gcd_pair(
  a : ZPoly,
  b : ZPoly,
  expected_deg : Int,
  h_in : UInt64,
) -> UInt64? {
  let (g, stats) = subresultant_gcd_with_stats(a, b)
  if g.deg() != expected_deg {
    return None
  }
  let qa = match a.exact_div_opt(g) {
    Some(q) => q
    None => return None
  }
  let qb = match b.exact_div_opt(g) {
    Some(q) => q
    None => return None
  }
  let coprime_check = subresultant_gcd(qa, qb)
  if coprime_check.deg() != 0 {
    return None
  }
  let mut h = hash_poly(h_in, g)
  h = fnv64(h, stats.steps.to_uint64())
  h = fnv64(h, stats.max_coeff_bits.to_uint64())
  Some(h)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Common-factor degree-12 / degree-13 polynomials with large coefficients
  let common = ZPoly::from_ints([3, -7, 2, 11, -5, 1]) // deg 5
  let u1 = ZPoly::from_ints([1, 4, -3, 7, 2, -1, 5, 3]) // deg 7
  let v1 = ZPoly::from_ints([-2, 5, 1, -4, 9, 2, -3, 1, 2]) // deg 8
  let a1 = common.mul(u1)
  let b1 = common.mul(v1)
  h = match verify_gcd_pair(a1, b1, 5, h) {
    Some(nh) => nh
    None => return 0xDEAD0001UL
  }

  // 2. Knuth-style subresultant stress pair (degree 10 & 9, coprime)
  let k1 = ZPoly::from_ints([21, -9, -4, 0, 5, 3, -2, 7, -1, 4, 1])
  let k2 = ZPoly::from_ints([-1, -6, 2, 4, -7, 1, 5, -3, 2, 3])
  h = match verify_gcd_pair(k1, k2, 0, h) {
    Some(nh) => nh
    None => return 0xDEAD0002UL
  }

  // 3. Chebyshev T_9(x) and T_15(x) share common factor T_3(x) (odd quotients 3 and 5),
  //    while T_10(x) and T_15(x) are coprime!
  let t9 = chebyshev_t(9)
  let t10 = chebyshev_t(10)
  let t15 = chebyshev_t(15)
  h = match verify_gcd_pair(t9, t15, 3, h) {
    Some(nh) => nh
    None => return 0xDEAD0003UL
  }
  h = match verify_gcd_pair(t10, t15, 0, h) {
    Some(nh) => nh
    None => return 0xDEAD0009UL
  }

  // 4. Sturm real root counting on Chebyshev T_10(x) in [-1, 1] and [0, 1]
  let seq_t10 = build_sturm_sequence(t10)
  let total_t10 = sturm_variations_inf(seq_t10, false) - sturm_variations_inf(seq_t10, true)
  let pos_t10 = count_roots_in_interval(seq_t10, bi_zero(), bi_one(), bi_one(), bi_one())
  if total_t10 != 10 || pos_t10 != 5 {
    return 0xDEAD0004UL
  }
  let brackets_t10 = isolate_real_roots(seq_t10, -2, 2, 10)
  if brackets_t10.length() != 10 {
    return 0xDEAD0005UL
  }
  h = fnv64(h, total_t10.to_uint64())
  for i = 0; i < brackets_t10.length(); i = i + 1 {
    h = hash_bigint(h, brackets_t10[i].lo_num)
    h = hash_bigint(h, brackets_t10[i].hi_num)
    h = hash_bigint(h, brackets_t10[i].den)
  }

  // 5. Sturm real root counting & isolation on Legendre P_8(x) (8 real roots in (-1, 1))
  let p8 = legendre_scaled(8)
  let seq_p8 = build_sturm_sequence(p8)
  let total_p8 = sturm_variations_inf(seq_p8, false) - sturm_variations_inf(seq_p8, true)
  let unit_p8 = count_roots_in_interval(seq_p8, @bigint.BigInt::from_int(-1), bi_one(), bi_one(), bi_one())
  if total_p8 != 8 || unit_p8 != 8 {
    return 0xDEAD0006UL
  }
  let brackets_p8 = isolate_real_roots(seq_p8, -1, 1, 10)
  if brackets_p8.length() != 8 {
    return 0xDEAD0007UL
  }
  h = fnv64(h, total_p8.to_uint64())
  for i = 0; i < brackets_p8.length(); i = i + 1 {
    h = hash_bigint(h, brackets_p8[i].lo_num)
    h = hash_bigint(h, brackets_p8[i].hi_num)
    h = hash_bigint(h, brackets_p8[i].den)
  }

  // 6. Square-free decomposition via Subresultant GCD on repeated-root polynomial:
  //    (x^2 - 2)^2 * (x^3 - 5x + 1)^2 * (3x - 1)^3 -> 2 + 3 + 1 = 6 distinct real roots!
  let f1 = ZPoly::from_ints([-2, 0, 1]) // x^2 - 2 (2 real roots)
  let f2 = ZPoly::from_ints([1, -5, 0, 1]) // x^3 - 5x + 1 (discriminant > 0 -> 3 real roots)
  let f3 = ZPoly::from_ints([-1, 3]) // 3x - 1 (1 real root)
  let mult_poly = f1.mul(f1).mul(f2).mul(f2).mul(f3).mul(f3).mul(f3)
  let seq_mult = build_sturm_sequence(mult_poly)
  let distinct_real = sturm_variations_inf(seq_mult, false) - sturm_variations_inf(seq_mult, true)
  if distinct_real != 6 {
    return 0xDEAD0008UL
  }
  h = fnv64(h, distinct_real.to_uint64())
  h = hash_poly(h, seq_mult[0])

  h
}
