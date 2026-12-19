///| Benchmark driver for Exact Rational Gaussian Elimination & Verified Interval Enclosures.

fn fnv64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_bigint(h0 : UInt64, x : @bigint.BigInt) -> UInt64 {
  let z = bi_zero()
  let mut h = fnv64(h0, if x < z { 1UL } else { 0UL })
  let mask = @bigint.BigInt::from_uint64(0xFFFFFFFFUL)
  let mut cur = bi_abs(x)
  while !cur.is_zero() {
    h = fnv64(h, (cur & mask).to_uint64())
    cur = cur >> 32
  }
  h
}

fn hash_rat(h0 : UInt64, r : Rat) -> UInt64 {
  hash_bigint(hash_bigint(h0, r.num), r.den)
}

fn solve_approx_f64(a_rat : Array[Array[Rat]], b_rat : Array[Rat]) -> Array[Double]? {
  let n = b_rat.length()
  let aug : Array[Array[Double]] = Array::makei(n, fn(r) {
    Array::makei(n + 1, fn(c) {
      if c < n { a_rat[r][c].to_f64() } else { b_rat[r].to_f64() }
    })
  })
  for col = 0; col < n; col = col + 1 {
    let mut piv = col
    let mut best = 0.0
    for r = col; r < n; r = r + 1 {
      let v = aug[r][col]
      let av = if v < 0.0 { -v } else { v }
      if av > best {
        best = av
        piv = r
      }
    }
    if best == 0.0 { return None }
    if piv != col {
      let tmp = aug[col]
      aug[col] = aug[piv]
      aug[piv] = tmp
    }
    let pv = aug[col][col]
    for c = col; c <= n; c = c + 1 {
      aug[col][c] = aug[col][c] / pv
    }
    for r = 0; r < n; r = r + 1 {
      if r == col { continue }
      let f = aug[r][col]
      for c = col + 1; c <= n; c = c + 1 {
        aug[r][c] = aug[r][c] - f * aug[col][c]
      }
      aug[r][col] = 0.0
    }
  }
  Some(Array::makei(n, fn(i) { aug[i][n] }))
}

fn build_hilbert_system(n : Int) -> (Array[Array[Rat]], Array[Rat]) {
  let a = Array::makei(n, fn(i) {
    Array::makei(n, fn(j) { Rat::from_pair(1, i + j + 1) })
  })
  let b = Array::makei(n, fn(i) {
    Rat::from_pair((i + 1) * 7 - 11, i + 3)
  })
  (a, b)
}

fn build_ill_cond_plane_system(n : Int) -> (Array[Array[Rat]], Array[Rat]) {
  // Nearly-collinear plane normal perturbations: A[i,j] = 1 + eps_i * (j+1)
  let a = Array::makei(n, fn(i) {
    Array::makei(n, fn(j) {
      let base = Rat::from_pair(1, j + 1)
      let eps = Rat::from_pair((i * 13 + j * 5 + 1), 100000)
      if i == j { base.add(eps) } else { base.sub(eps) }
    })
  })
  let b = Array::makei(n, fn(i) { Rat::from_pair(i * 3 - 5, 17) })
  (a, b)
}

fn run_linear_case(
  a : Array[Array[Rat]],
  b : Array[Rat],
  h_in : UInt64,
  err_base : UInt64,
) -> (UInt64, UInt64) {
  let x_exact = match solve_rational_system(a, b) {
    Some(x) => x
    None => return (0UL, err_base | 1UL)
  }
  let x_approx = match solve_approx_f64(a, b) {
    Some(x) => x
    None => return (0UL, err_base | 2UL)
  }
  let encl = match verified_interval_solve(a, b, x_approx) {
    Some(e) => e
    None => return (0UL, err_base | 3UL)
  }

  let n = x_exact.length()
  let mut h = h_in
  for i = 0; i < n; i = i + 1 {
    if !encl[i].contains_rat(x_exact[i]) {
      return (0UL, err_base | 4UL)
    }
    h = hash_rat(h, x_exact[i])
    let w_q = (encl[i].width() * 1.0e12).to_int64().reinterpret_as_uint64()
    h = fnv64(h, w_q)
  }
  (h, 0UL)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Ill-conditioned Hilbert matrices H_4, H_5, H_6
  for n = 4; n <= 6; n = n + 1 {
    let (a, b) = build_hilbert_system(n)
    let (nh, err) = run_linear_case(a, b, h, 0xDEAD0100UL | (n.to_uint64() << 4))
    if err != 0UL { return err }
    h = nh
  }

  // 2. Nearly-parallel ill-conditioned 6x6 & 8x8 plane intersection systems
  let (a_p6, b_p6) = build_ill_cond_plane_system(6)
  let (nh6, err6) = run_linear_case(a_p6, b_p6, h, 0xDEAD0200UL)
  if err6 != 0UL { return err6 }
  h = nh6
  let (a_p8, b_p8) = build_ill_cond_plane_system(8)
  let (nh8, err8) = run_linear_case(a_p8, b_p8, h, 0xDEAD0300UL)
  if err8 != 0UL { return err8 }
  h = nh8

  // 3. Adaptive Interval-Filtered Geometric Predicates (near-collinear & near-cocircular)
  let mut cert_cnt = 0
  let mut esc_cnt = 0
  let big_scale = 100000000 // forces double-precision loss on perturbations of 1/10^9!
  for k = 0; k < 60; k = k + 1 {
    let p0 : Pt2 = { x: Rat::from_int(0), y: Rat::from_int(0) }
    let p1 : Pt2 = {
      x: Rat::from_pair(big_scale + k, 1),
      y: Rat::from_pair(big_scale + 2 * k, 1),
    }
    let delta = if k % 5 == 0 {
      0
    } else if (k & 1) == 0 {
      1
    } else {
      -1
    }
    let p2 : Pt2 = {
      x: Rat::from_pair(2 * (big_scale + k), 1),
      y: Rat::from_pair(2 * (big_scale + 2 * k), 1).add(Rat::from_pair(delta, 1000000000)),
    }
    let (s_cert, escalated) = orient2d_certified(p0, p1, p2)
    let s_exact = orient2d_exact(p0, p1, p2)
    if s_cert != s_exact {
      return 0xDEAD0020UL
    }
    if escalated { esc_cnt = esc_cnt + 1 } else { cert_cnt = cert_cnt + 1 }
    h = fnv64(h, (s_cert + 2).to_uint64())

    // Near-cocircular test around unit circle perturbation
    let ca : Pt2 = { x: Rat::from_int(1), y: Rat::from_int(0) }
    let cb : Pt2 = { x: Rat::from_int(0), y: Rat::from_int(1) }
    let cc : Pt2 = { x: Rat::from_int(-1), y: Rat::from_int(0) }
    let cd : Pt2 = {
      x: Rat::from_pair(3, 5),
      y: Rat::from_pair(4, 5).add(Rat::from_pair(delta, 1000000000)),
    }
    let (ic_cert, ic_esc) = incircle_certified(ca, cb, cc, cd)
    let ic_exact = incircle_exact(ca, cb, cc, cd)
    if ic_cert != ic_exact {
      return 0xDEAD0021UL
    }
    if ic_esc { esc_cnt = esc_cnt + 1 } else { cert_cnt = cert_cnt + 1 }
    h = fnv64(h, (ic_cert + 2).to_uint64())
  }

  h = fnv64(h, cert_cnt.to_uint64())
  h = fnv64(h, esc_cnt.to_uint64())
  h
}
