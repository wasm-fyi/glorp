pub struct DenseLU {
  n : Int
  lu : FixedArray[Double]
  piv : FixedArray[Int]
}

fn abs_f64(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

pub fn factor_shifted(a : FixedArray[Double], n : Int, sigma : Double) -> DenseLU {
  let lu = FixedArray::make(n * n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let row_off = i * n
    for j = 0; j < n; j = j + 1 {
      let mut v = a[row_off + j]
      if i == j {
        v = v - sigma
      }
      lu[row_off + j] = v
    }
  }

  let piv = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    piv[i] = i
  }

  for k = 0; k < n; k = k + 1 {
    let mut best_row = k
    let mut best_val = abs_f64(lu[k * n + k])
    for i = k + 1; i < n; i = i + 1 {
      let v = abs_f64(lu[i * n + k])
      if v > best_val {
        best_val = v
        best_row = i
      }
    }

    if best_row != k {
      let rk = k * n
      let rb = best_row * n
      for j = 0; j < n; j = j + 1 {
        let tmp = lu[rk + j]
        lu[rk + j] = lu[rb + j]
        lu[rb + j] = tmp
      }
      let tp = piv[k]
      piv[k] = piv[best_row]
      piv[best_row] = tp
    }

    let kk = k * n + k
    let mut diag = lu[kk]
    if abs_f64(diag) < 1.0e-13 {
      diag = if diag >= 0.0 { 1.0e-13 } else { -1.0e-13 }
      lu[kk] = diag
    }
    let inv_diag = 1.0 / diag

    for i = k + 1; i < n; i = i + 1 {
      let ri = i * n
      let mult = lu[ri + k] * inv_diag
      lu[ri + k] = mult
      let rk = k * n
      for j = k + 1; j < n; j = j + 1 {
        lu[ri + j] = lu[ri + j] - mult * lu[rk + j]
      }
    }
  }

  { n, lu, piv }
}

pub fn solve_lu(fac : DenseLU, rhs : FixedArray[Double], out : FixedArray[Double]) -> Unit {
  let n = fac.n
  for i = 0; i < n; i = i + 1 {
    out[i] = rhs[fac.piv[i]]
  }

  // Forward substitution: L * y = P * rhs (unit diagonal)
  for i = 0; i < n; i = i + 1 {
    let mut sum = out[i]
    let ri = i * n
    for j = 0; j < i; j = j + 1 {
      sum = sum - fac.lu[ri + j] * out[j]
    }
    out[i] = sum
  }

  // Backward substitution: U * x = y
  let mut i = n - 1
  while i >= 0 {
    let mut sum = out[i]
    let ri = i * n
    for j = i + 1; j < n; j = j + 1 {
      sum = sum - fac.lu[ri + j] * out[j]
    }
    out[i] = sum / fac.lu[ri + i]
    i = i - 1
  }
}
