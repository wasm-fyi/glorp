// Symmetric tridiagonal matrix representation, Gershgorin bounds,
// Sturm inertia count, and residual / orthogonality verifiers.

pub struct Tridiag {
  n : Int
  d : FixedArray[Double] // length n
  e : FixedArray[Double] // length n - 1
}

pub fn Tridiag::gershgorin_bounds(self : Tridiag) -> (Double, Double) {
  let n = self.n
  let mut lo = self.d[0] - (if n > 1 { self.e[0].abs() } else { 0.0 })
  let mut hi = self.d[0] + (if n > 1 { self.e[0].abs() } else { 0.0 })
  for i = 1; i < n; i = i + 1 {
    let left = self.e[i - 1].abs()
    let right = if i + 1 < n { self.e[i].abs() } else { 0.0 }
    let rad = left + right
    let li = self.d[i] - rad
    let ui = self.d[i] + rad
    if li < lo {
      lo = li
    }
    if ui > hi {
      hi = ui
    }
  }
  (lo, hi)
}

pub fn Tridiag::frobenius_norm(self : Tridiag) -> Double {
  let mut s = 0.0
  for i = 0; i < self.n; i = i + 1 {
    s = s + self.d[i] * self.d[i]
  }
  for i = 0; i < self.n - 1; i = i + 1 {
    s = s + 2.0 * self.e[i] * self.e[i]
  }
  s.sqrt()
}

/// Counts eigenvalues of T strictly less than `shift` using IEEE-safe Sturm sequence.
pub fn Tridiag::neg_count(self : Tridiag, shift : Double) -> Int {
  let n = self.n
  let mut cnt = 0
  let mut d_cur = self.d[0] - shift
  if d_cur < 0.0 {
    cnt = cnt + 1
  }
  for i = 1; i < n; i = i + 1 {
    let denom = if d_cur.abs() < 1.0e-30 {
      if d_cur >= 0.0 { 1.0e-30 } else { -1.0e-30 }
    } else {
      d_cur
    }
    let e_prev = self.e[i - 1]
    d_cur = (self.d[i] - shift) - (e_prev * e_prev) / denom
    if d_cur < 0.0 {
      cnt = cnt + 1
    }
  }
  cnt
}

/// Computes eigenvalues with 0-based indices [k_lo .. k_hi] (inclusive)
/// via bisection to high precision.
pub fn Tridiag::bisect_range(
  self : Tridiag,
  k_lo : Int,
  k_hi : Int,
) -> Array[Double] {
  let (gl, gu) = self.gershgorin_bounds()
  let span = (gu - gl).max(1.0)
  let pad = span * 1.0e-4 + 1.0e-12
  let lo0 = gl - pad
  let hi0 = gu + pad

  let count = k_hi - k_lo + 1
  let eigs : Array[Double] = Array::make(count, 0.0)
  let tol = span * 1.0e-15 + 1.0e-15

  for idx = 0; idx < count; idx = idx + 1 {
    let k = k_lo + idx
    let mut lo = if idx > 0 { eigs[idx - 1] - tol * 4.0 } else { lo0 }
    let mut hi = hi0
    if lo < lo0 {
      lo = lo0
    }
    for _step = 0; _step < 64; _step = _step + 1 {
      let mid = 0.5 * (lo + hi)
      if hi - lo <= tol * (1.0 + mid.abs() / span) {
        break
      }
      if self.neg_count(mid) <= k {
        lo = mid
      } else {
        hi = mid
      }
    }
    eigs[idx] = 0.5 * (lo + hi)
  }
  eigs
}

/// Computes relative residual ||T * V - V * diag(eigs)||_F / (||T||_F * sqrt(k))
/// and orthogonality error ||V^T * V - I_k||_F / sqrt(k).
pub fn verify_eigenpairs(
  t : Tridiag,
  eigs : Array[Double],
  vecs : Array[FixedArray[Double]],
) -> (Double, Double) {
  let n = t.n
  let k = vecs.length()
  let mut res2 = 0.0
  for c = 0; c < k; c = c + 1 {
    let v = vecs[c]
    let lam = eigs[c]
    for i = 0; i < n; i = i + 1 {
      let mut tv = t.d[i] * v[i]
      if i > 0 {
        tv = tv + t.e[i - 1] * v[i - 1]
      }
      if i + 1 < n {
        tv = tv + t.e[i] * v[i + 1]
      }
      let diff = tv - lam * v[i]
      res2 = res2 + diff * diff
    }
  }
  let t_norm = t.frobenius_norm().max(1.0)
  let rel_res = res2.sqrt() / (t_norm * k.to_double().sqrt())

  let mut orth2 = 0.0
  for i = 0; i < k; i = i + 1 {
    let vi = vecs[i]
    for j = 0; j < k; j = j + 1 {
      let vj = vecs[j]
      let mut dot = 0.0
      for r = 0; r < n; r = r + 1 {
        dot = dot + vi[r] * vj[r]
      }
      let target = if i == j { 1.0 } else { 0.0 }
      let d = dot - target
      orth2 = orth2 + d * d
    }
  }
  let orth_err = orth2.sqrt() / k.to_double().sqrt()
  (rel_res, orth_err)
}
