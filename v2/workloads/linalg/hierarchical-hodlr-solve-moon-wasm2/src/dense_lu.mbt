// Dense partial-pivoting LU factorization, triangular solves, and vector norms

pub fn lu_factorize(mat : DenseMat) -> LuFactor {
  let n = mat.rows
  let lu = Array::make(n * n, 0.0)
  for i = 0; i < n * n; i = i + 1 {
    lu[i] = mat.data[i]
  }
  let piv = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    piv[i] = i
  }

  for k = 0; k < n; k = k + 1 {
    // Partial pivot selection
    let mut best_row = k
    let mut best_val = lu[k * n + k].abs()
    for i = k + 1; i < n; i = i + 1 {
      let v = lu[i * n + k].abs()
      if v > best_val {
        best_val = v
        best_row = i
      }
    }
    if best_row != k {
      let tp = piv[k]
      piv[k] = piv[best_row]
      piv[best_row] = tp
      for j = 0; j < n; j = j + 1 {
        let tmp = lu[k * n + j]
        lu[k * n + j] = lu[best_row * n + j]
        lu[best_row * n + j] = tmp
      }
    }

    let diag = lu[k * n + k]
    if diag.abs() < 1.0e-15 {
      continue
    }
    let inv_d = 1.0 / diag
    for i = k + 1; i < n; i = i + 1 {
      let lik = lu[i * n + k] * inv_d
      lu[i * n + k] = lik
      for j = k + 1; j < n; j = j + 1 {
        lu[i * n + j] = lu[i * n + j] - lik * lu[k * n + j]
      }
    }
  }
  { n, lu, piv }
}

pub fn lu_solve_vec(fac : LuFactor, rhs : Array[Double]) -> Array[Double] {
  let n = fac.n
  let x = Array::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    x[i] = rhs[fac.piv[i]]
  }
  // Forward substitution L y = P b
  for i = 0; i < n; i = i + 1 {
    let mut sum = x[i]
    for j = 0; j < i; j = j + 1 {
      sum = sum - fac.lu[i * n + j] * x[j]
    }
    x[i] = sum
  }
  // Back substitution U x = y
  for ii = 0; ii < n; ii = ii + 1 {
    let i = n - 1 - ii
    let mut sum = x[i]
    for j = i + 1; j < n; j = j + 1 {
      sum = sum - fac.lu[i * n + j] * x[j]
    }
    let d = fac.lu[i * n + i]
    x[i] = if d.abs() > 1.0e-15 { sum / d } else { 0.0 }
  }
  x
}

/// Multi-RHS dense solve: returns X (n x nrhs) satisfying A * X = B
pub fn lu_solve_mat(fac : LuFactor, rhs : DenseMat) -> DenseMat {
  let n = fac.n
  let nrhs = rhs.cols
  let out = DenseMat::zeros(n, nrhs)
  if nrhs == 0 {
    return out
  }
  // Permute rows
  for i = 0; i < n; i = i + 1 {
    let src_row = fac.piv[i]
    for c = 0; c < nrhs; c = c + 1 {
      out.data[i * nrhs + c] = rhs.data[src_row * nrhs + c]
    }
  }
  // Forward substitution
  for i = 0; i < n; i = i + 1 {
    for j = 0; j < i; j = j + 1 {
      let lij = fac.lu[i * n + j]
      if lij != 0.0 {
        for c = 0; c < nrhs; c = c + 1 {
          out.data[i * nrhs + c] =
            out.data[i * nrhs + c] - lij * out.data[j * nrhs + c]
        }
      }
    }
  }
  // Back substitution
  for ii = 0; ii < n; ii = ii + 1 {
    let i = n - 1 - ii
    for j = i + 1; j < n; j = j + 1 {
      let uij = fac.lu[i * n + j]
      if uij != 0.0 {
        for c = 0; c < nrhs; c = c + 1 {
          out.data[i * nrhs + c] =
            out.data[i * nrhs + c] - uij * out.data[j * nrhs + c]
        }
      }
    }
    let d = fac.lu[i * n + i]
    let inv_d = if d.abs() > 1.0e-15 { 1.0 / d } else { 0.0 }
    for c = 0; c < nrhs; c = c + 1 {
      out.data[i * nrhs + c] = out.data[i * nrhs + c] * inv_d
    }
  }
  out
}

pub fn vec_norm2(v : Array[Double]) -> Double {
  let mut s = 0.0
  for i = 0; i < v.length(); i = i + 1 {
    s = s + v[i] * v[i]
  }
  s.sqrt()
}

pub fn vec_diff_norm2(a : Array[Double], b : Array[Double]) -> Double {
  let mut s = 0.0
  for i = 0; i < a.length(); i = i + 1 {
    let d = a[i] - b[i]
    s = s + d * d
  }
  s.sqrt()
}
