fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let s = x * scale
  let rounded = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  rounded.reinterpret_as_uint64()
}

fn sin_f64(x : Double) -> Double {
  let two_pi = 6.28318530717958647692
  let pi = 3.14159265358979323846
  let mut t = x - (x / two_pi).floor() * two_pi
  if t > pi {
    t = t - two_pi
  }
  if t > pi * 0.5 {
    t = pi - t
  } else if t < -pi * 0.5 {
    t = -pi - t
  }
  let t2 = t * t
  let mut term = t
  let mut sum = t
  for k = 1; k <= 8; k = k + 1 {
    term = term * (-t2) / ((2 * k) * (2 * k + 1)).to_double()
    sum = sum + term
  }
  sum
}

fn cos_f64(x : Double) -> Double {
  sin_f64(x + 1.57079632679489661923)
}

fn build_kat_matrix(n : Int) -> FixedArray[Double] {
  // Diagonally-spaced symmetric matrix with mild rank-1 coupling:
  // eigenvalues sit very close to 1, 2, ..., n
  let a = FixedArray::make(n * n, 0.0)
  for i = 0; i < n; i = i + 1 {
    for j = 0; j < n; j = j + 1 {
      let ui = sin_f64((i + 1).to_double() * 0.17) * 0.08
      let uj = sin_f64((j + 1).to_double() * 0.17) * 0.08
      let mut v = ui * uj
      if i == j {
        v = v + (i + 1).to_double()
      }
      a[i * n + j] = v
    }
  }
  a
}

fn build_banded_sym_matrix(n : Int) -> FixedArray[Double] {
  // 5-diagonal discrete 1D biharmonic/Laplacian + graded potential matrix
  let a = FixedArray::make(n * n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let pot = 2.4 * ((i + 1).to_double() / n.to_double()) + 0.15 * cos_f64(i.to_double() * 0.41)
    a[i * n + i] = 2.6 + pot
    if i + 1 < n {
      a[i * n + (i + 1)] = -0.75
      a[(i + 1) * n + i] = -0.75
    }
    if i + 2 < n {
      a[i * n + (i + 2)] = 0.12
      a[(i + 2) * n + i] = 0.12
    }
  }
  a
}

fn build_nonsym_matrix(n : Int) -> FixedArray[Double] {
  // Mildly nonsymmetric tridiagonal + decaying off-diagonal coupling (real eigenvalues)
  let a = FixedArray::make(n * n, 0.0)
  for i = 0; i < n; i = i + 1 {
    a[i * n + i] = 1.5 + 0.25 * i.to_double()
    if i + 1 < n {
      a[i * n + (i + 1)] = -0.35
      a[(i + 1) * n + i] = -0.15
    }
    if i + 3 < n && (i % 4) == 0 {
      a[i * n + (i + 3)] = 0.06
      a[(i + 3) * n + i] = -0.02
    }
  }
  a
}

fn make_seed_vec(n : Int, seed : Int) -> FixedArray[Double] {
  let v = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    v[i] = 1.0 + 0.35 * ((i * 7 + seed * 13) % 19).to_double() / 19.0
  }
  v
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Known-answer test on 16x16 matrix with shifts 5.15 and 11.82
  let a_kat = build_kat_matrix(16)
  let v_kat = make_seed_vec(16, 1)
  let kat_shifts = [5.15, 11.82]
  for s = 0; s < 2; s = s + 1 {
    let res = inverse_iteration(a_kat, 16, kat_shifts[s], v_kat, 60, 1.0e-11)
    if res.res_norm > 1.0e-10 {
      return 0xDEAD0001UL + s.to_uint64()
    }
    let diff = res.lambda - kat_shifts[s]
    let adiff = if diff < 0.0 { -diff } else { diff }
    if adiff > 0.35 {
      return 0xDEAD0010UL + s.to_uint64()
    }
    h = fnv1a_u64(h, res.iters.to_uint64())
    h = fnv1a_u64(h, quantize_f64(res.lambda, 1.0e9))
  }

  // 2. Interior eigenpairs of 32x32 symmetric 5-diagonal operator across 4 shifts
  let a_sym = build_banded_sym_matrix(32)
  let v_sym = make_seed_vec(32, 2)
  let sym_shifts = [1.85, 2.75, 3.65, 4.55]
  for s = 0; s < 4; s = s + 1 {
    let res = inverse_iteration(a_sym, 32, sym_shifts[s], v_sym, 240, 1.0e-11)
    if res.res_norm > 1.0e-9 {
      return 0xDEAD0100UL + s.to_uint64()
    }
    h = fnv1a_u64(h, res.iters.to_uint64())
    h = fnv1a_u64(h, quantize_f64(res.lambda, 1.0e9))
    for i = 0; i < 32; i = i + 1 {
      let av = if res.eigvec[i] < 0.0 { -res.eigvec[i] } else { res.eigvec[i] }
      h = fnv1a_u64(h, quantize_f64(av, 1.0e8))
    }
  }

  // 3. Interior eigenpairs of 28x28 nonsymmetric matrix across 3 shifts
  let a_ns = build_nonsym_matrix(28)
  let v_ns = make_seed_vec(28, 3)
  let ns_shifts = [2.78, 4.52, 6.26]
  for s = 0; s < 3; s = s + 1 {
    let res = inverse_iteration(a_ns, 28, ns_shifts[s], v_ns, 100, 1.0e-10)
    if res.res_norm > 1.0e-9 {
      return 0xDEAD0200UL + s.to_uint64()
    }
    h = fnv1a_u64(h, res.iters.to_uint64())
    h = fnv1a_u64(h, quantize_f64(res.lambda, 1.0e9))
    for i = 0; i < 28; i = i + 1 {
      let av = if res.eigvec[i] < 0.0 { -res.eigvec[i] } else { res.eigvec[i] }
      h = fnv1a_u64(h, quantize_f64(av, 1.0e8))
    }
  }

  h
}
