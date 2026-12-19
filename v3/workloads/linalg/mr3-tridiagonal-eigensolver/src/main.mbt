// Benchmark entry point for Dhillon-Parlett MRRR O(n^2) tridiagonal eigensolver.

fn mix64(h : UInt64, x : UInt64) -> UInt64 {
  let mut z = h ^ x
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn quantize_double(v : Double, scale : Double) -> UInt64 {
  let q = (v * scale).round().to_int64()
  q.reinterpret_as_uint64()
}

/// Builds discrete 1D SPD Sturm-Liouville tridiagonal matrix with spatially varying weights.
fn build_sturm_liouville(n : Int) -> Tridiag {
  let d : FixedArray[Double] = FixedArray::make(n, 0.0)
  let e : FixedArray[Double] = FixedArray::make(n - 1, 0.0)
  for i = 0; i < n; i = i + 1 {
    let x = (i + 1).to_double() / (n + 1).to_double()
    d[i] = 2.05 + 0.65 * @math.sin(x * 3.141592653589793) + 0.15 * x * x
  }
  for i = 0; i < n - 1; i = i + 1 {
    let x = (i + 1).to_double() / (n + 1).to_double()
    e[i] = -(0.85 + 0.2 * @math.cos(2.0 * x))
  }
  { n, d, e }
}

/// Builds classic Wilkinson W_{2m+1}^+ matrix: d[i] = |m - i|, e[i] = 1.0.
/// Notorious for pairs of eigenvalues agreeing to 10-14 digits.
fn build_wilkinson(m : Int) -> Tridiag {
  let n = 2 * m + 1
  let d : FixedArray[Double] = FixedArray::make(n, 0.0)
  let e : FixedArray[Double] = FixedArray::make(n - 1, 1.0)
  for i = 0; i < n; i = i + 1 {
    d[i] = (m - i).abs().to_double()
  }
  { n, d, e }
}

/// Builds Clement-like tridiagonal matrix with symmetric off-diagonals and zero-centered diagonal.
fn build_graded_tridiag(n : Int) -> Tridiag {
  let d : FixedArray[Double] = FixedArray::make(n, 0.0)
  let e : FixedArray[Double] = FixedArray::make(n - 1, 0.0)
  for i = 0; i < n; i = i + 1 {
    d[i] = 0.25 * (i.to_double() - 0.5 * n.to_double()) + 0.3 * @math.cos(i.to_double() * 0.4)
  }
  for i = 0; i < n - 1; i = i + 1 {
    e[i] = ((i + 1).to_double() * (n - i - 1).to_double()).sqrt() * 0.08 + 0.5
  }
  { n, d, e }
}

fn hash_mr3_case(h_in : UInt64, t : Tridiag, k_lo : Int, k_hi : Int) -> UInt64 {
  let out = solve_mr3_range(t, k_lo, k_hi)
  let (rel_res, orth_err) = verify_eigenpairs(t, out.eigvals, out.eigvecs)
  if !(rel_res < 1.0e-8) || !(orth_err < 1.0e-8) {
    abort("MR3 verification failed")
  }

  let mut h = mix64(h_in, out.tree_nodes.to_uint64())
  h = mix64(h, out.max_depth.to_uint64())
  h = mix64(h, out.cluster_splits.to_uint64())
  h = mix64(h, quantize_double(rel_res, 1.0e13))
  h = mix64(h, quantize_double(orth_err, 1.0e13))

  let k = out.eigvals.length()
  for c = 0; c < k; c = c + 1 {
    h = mix64(h, quantize_double(out.eigvals[c], 1.0e9))
    // Canonicalize sign by largest-magnitude entry
    let v = out.eigvecs[c]
    let mut max_i = 0
    let mut max_a = 0.0
    for r = 0; r < t.n; r = r + 1 {
      let a = v[r].abs()
      if a > max_a {
        max_a = a
        max_i = r
      }
    }
    let sgn = if v[max_i] < 0.0 { -1.0 } else { 1.0 }
    let step = if t.n > 16 { t.n / 16 } else { 1 }
    for r = 0; r < t.n; r = r + step {
      h = mix64(h, quantize_double(sgn * v[r], 1.0e7))
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut h = 0xCBF29CE484222325UL

  // Case 1: 80x80 Sturm-Liouville tridiagonal, 24 smallest eigenpairs [0..23]
  let t1 = build_sturm_liouville(80)
  h = hash_mr3_case(h, t1, 0, 23)

  // Case 2: Wilkinson W_{65}^+ (m=32, n=65), top 18 eigenpairs [47..64] with near-degenerate pairs
  let t2 = build_wilkinson(32)
  h = hash_mr3_case(h, t2, 47, 64)

  // Case 3: 96x96 graded Clement-like tridiagonal, 28 interior eigenpairs [32..59]
  let t3 = build_graded_tridiag(96)
  h = hash_mr3_case(h, t3, 32, 59)

  h
}
