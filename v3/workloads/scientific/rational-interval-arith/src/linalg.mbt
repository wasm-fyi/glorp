///| Exact BigInt Rational Gaussian Elimination & Krawczyk Interval Verification.

pub fn solve_rational_system(
  a_in : Array[Array[Rat]],
  b_in : Array[Rat],
) -> Array[Rat]? {
  let n = b_in.length()
  let aug : Array[Array[Rat]] = Array::makei(n, fn(r) {
    Array::makei(n + 1, fn(c) {
      if c < n { a_in[r][c] } else { b_in[r] }
    })
  })

  for col = 0; col < n; col = col + 1 {
    let mut piv = -1
    for r = col; r < n; r = r + 1 {
      if !aug[r][col].is_zero() {
        piv = r
        break
      }
    }
    if piv < 0 {
      return None
    }
    if piv != col {
      let tmp = aug[col]
      aug[col] = aug[piv]
      aug[piv] = tmp
    }

    let piv_val = aug[col][col]
    for c = col; c <= n; c = c + 1 {
      aug[col][c] = aug[col][c].div(piv_val)
    }

    for r = 0; r < n; r = r + 1 {
      if r == col {
        continue
      }
      let factor = aug[r][col]
      if factor.is_zero() {
        continue
      }
      aug[r][col] = Rat::zero()
      for c = col + 1; c <= n; c = c + 1 {
        aug[r][c] = aug[r][c].sub(factor.mul(aug[col][c]))
      }
    }
  }

  Some(Array::makei(n, fn(i) { aug[i][n] }))
}

///| Approximate floating-point matrix inverse R ~= A^(-1) for Krawczyk preconditioning.
fn approx_inverse_f64(a_rat : Array[Array[Rat]]) -> Array[Array[Double]]? {
  let n = a_rat.length()
  let aug : Array[Array[Double]] = Array::makei(n, fn(r) {
    Array::makei(2 * n, fn(c) {
      if c < n {
        a_rat[r][c].to_f64()
      } else if c - n == r {
        1.0
      } else {
        0.0
      }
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
    if best == 0.0 {
      return None
    }
    if piv != col {
      let tmp = aug[col]
      aug[col] = aug[piv]
      aug[piv] = tmp
    }
    let pv = aug[col][col]
    for c = col; c < 2 * n; c = c + 1 {
      aug[col][c] = aug[col][c] / pv
    }
    for r = 0; r < n; r = r + 1 {
      if r == col {
        continue
      }
      let f = aug[r][col]
      for c = col + 1; c < 2 * n; c = c + 1 {
        aug[r][c] = aug[r][c] - f * aug[col][c]
      }
      aug[r][col] = 0.0
    }
  }

  Some(Array::makei(n, fn(r) {
    Array::makei(n, fn(c) { aug[r][n + c] })
  }))
}

///| Computes verified interval enclosure X_i containing exact x* = A^(-1) b
///| using Rump's preconditioned Krawczyk/Neumann operator with exact residual evaluation.
pub fn verified_interval_solve(
  a_rat : Array[Array[Rat]],
  b_rat : Array[Rat],
  x_approx : Array[Double],
) -> Array[Interval]? {
  let n = b_rat.length()
  let r_mat = match approx_inverse_f64(a_rat) {
    Some(m) => m
    None => return None
  }

  // Exact residual r_rat = b - A * x_approx converted to tight intervals
  let x_rat = Array::makei(n, fn(i) { Rat::from_f64_exact(x_approx[i]) })
  let res_iv : Array[Interval] = Array::makei(n, fn(i) {
    let mut sum = b_rat[i]
    for j = 0; j < n; j = j + 1 {
      sum = sum.sub(a_rat[i][j].mul(x_rat[j]))
    }
    sum.to_interval()
  })

  // Interval matrix C = I - R * A
  let c_iv : Array[Array[Interval]] = Array::makei(n, fn(i) {
    Array::makei(n, fn(j) {
      let mut acc = if i == j { Interval::point(1.0) } else { Interval::point(0.0) }
      for k = 0; k < n; k = k + 1 {
        let rik = Interval::point(r_mat[i][k])
        let akj = a_rat[k][j].to_interval()
        acc = acc.sub(rik.mul(akj))
      }
      acc
    })
  })

  // Row-sum contraction norm ||C||_inf
  let mut norm_c = 0.0
  for i = 0; i < n; i = i + 1 {
    let mut row_sum = 0.0
    for j = 0; j < n; j = j + 1 {
      row_sum = next_up(row_sum + c_iv[i][j].mag())
    }
    if row_sum > norm_c {
      norm_c = row_sum
    }
  }
  if norm_c >= 0.999999 {
    return None
  }

  // z = R * res_iv
  let z_iv : Array[Interval] = Array::makei(n, fn(i) {
    let mut acc = Interval::point(0.0)
    for j = 0; j < n; j = j + 1 {
      acc = acc.add(Interval::point(r_mat[i][j]).mul(res_iv[j]))
    }
    acc
  })

  let mut norm_z = 0.0
  for i = 0; i < n; i = i + 1 {
    let m = z_iv[i].mag()
    if m > norm_z {
      norm_z = m
    }
  }
  let one_minus_c = next_down(1.0 - norm_c)
  if one_minus_c <= 0.0 {
    return None
  }
  let delta = next_up(norm_z / one_minus_c)
  let box_err = Interval::new(-delta, delta)

  // Enclosure X_i = x_approx[i] + z_i + sum_j C_{ij} * [-delta, delta]
  Some(Array::makei(n, fn(i) {
    let mut corr = z_iv[i]
    for j = 0; j < n; j = j + 1 {
      corr = corr.add(c_iv[i][j].mul(box_err))
    }
    Interval::point(x_approx[i]).add(corr)
  }))
}
