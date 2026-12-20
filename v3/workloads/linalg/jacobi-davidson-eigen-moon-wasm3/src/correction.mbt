/// Applies the orthogonal projector P = (I - Q_lock Q_lock^T)(I - u u^T) to vector `x` in place.
fn project_perp(
  x : FixedArray[Double],
  u : FixedArray[Double],
  locked : FixedArray[FixedArray[Double]],
  num_locked : Int,
  n : Int
) -> Unit {
  for _pass = 0; _pass < 2; _pass = _pass + 1 {
    for j = 0; j < num_locked; j = j + 1 {
      let c = dot_vec(x, locked[j], n)
      axpy_vec(-c, locked[j], x, n)
    }
    let cu = dot_vec(x, u, n)
    axpy_vec(-cu, u, x, n)
  }
}

/// Applies the Jacobi-Davidson correction operator:
///   y = P * (A - theta * I) * P * x
fn apply_jd_operator(
  a : CsrMatrix,
  theta : Double,
  u : FixedArray[Double],
  locked : FixedArray[FixedArray[Double]],
  num_locked : Int,
  x : FixedArray[Double],
  tmp_px : FixedArray[Double],
  y : FixedArray[Double]
) -> Unit {
  let n = a.n
  copy_vec(x, tmp_px, n)
  project_perp(tmp_px, u, locked, num_locked, n)
  spmv(a, tmp_px, y)
  axpy_vec(-theta, tmp_px, y, n)
  project_perp(y, u, locked, num_locked, n)
}

/// Applies projected Jacobi diagonal preconditioner: z = P * (D - theta * I)^{-1} * v
fn apply_jd_precond(
  a : CsrMatrix,
  theta : Double,
  u : FixedArray[Double],
  locked : FixedArray[FixedArray[Double]],
  num_locked : Int,
  v : FixedArray[Double],
  z : FixedArray[Double]
) -> Unit {
  let n = a.n
  for i = 0; i < n; i = i + 1 {
    let mut d = a.diag[i] - theta
    if abs_f64(d) < 0.05 {
      d = if d >= 0.0 { 0.05 } else { -0.05 }
    }
    z[i] = v[i] / d
  }
  project_perp(z, u, locked, num_locked, n)
}

/// Solves the Jacobi-Davidson orthogonal complement correction equation:
///   (I - Q Q^T)(I - u u^T)(A - theta I)(I - u u^T)(I - Q Q^T) t = -r
/// using inner right-preconditioned GMRES(inner_m).
pub fn solve_correction_gmres(
  a : CsrMatrix,
  theta : Double,
  u : FixedArray[Double],
  r : FixedArray[Double],
  locked : FixedArray[FixedArray[Double]],
  num_locked : Int,
  inner_m : Int,
  t_out : FixedArray[Double]
) -> Int {
  let n = a.n
  zero_vec(t_out, n)

  let rhs = FixedArray::make(n, 0.0)
  scale_copy_vec(-1.0, r, rhs, n)
  project_perp(rhs, u, locked, num_locked, n)

  let beta = norm2_vec(rhs, n)
  if beta <= 1.0e-30 {
    return 0
  }

  let v_basis = FixedArray::makei(inner_m + 1, fn(_i) { FixedArray::make(n, 0.0) })
  let z_basis = FixedArray::makei(inner_m, fn(_i) { FixedArray::make(n, 0.0) })
  let h_mat = FixedArray::make((inner_m + 1) * inner_m, 0.0)
  let cs = FixedArray::make(inner_m, 0.0)
  let sn = FixedArray::make(inner_m, 0.0)
  let g_vec = FixedArray::make(inner_m + 1, 0.0)
  let tmp_px = FixedArray::make(n, 0.0)
  let w_vec = FixedArray::make(n, 0.0)

  scale_copy_vec(1.0 / beta, rhs, v_basis[0], n)
  g_vec[0] = beta

  let mut steps_done = 0
  for j = 0; j < inner_m; j = j + 1 {
    apply_jd_precond(a, theta, u, locked, num_locked, v_basis[j], z_basis[j])
    apply_jd_operator(a, theta, u, locked, num_locked, z_basis[j], tmp_px, w_vec)

    for i = 0; i <= j; i = i + 1 {
      let hij = dot_vec(w_vec, v_basis[i], n)
      h_mat[i * inner_m + j] = hij
      axpy_vec(-hij, v_basis[i], w_vec, n)
    }

    let h_next = norm2_vec(w_vec, n)
    h_mat[(j + 1) * inner_m + j] = h_next
    if h_next > 1.0e-14 {
      scale_copy_vec(1.0 / h_next, w_vec, v_basis[j + 1], n)
    }

    for i = 0; i < j; i = i + 1 {
      let t = cs[i] * h_mat[i * inner_m + j] + sn[i] * h_mat[(i + 1) * inner_m + j]
      h_mat[(i + 1) * inner_m + j] = -sn[i] * h_mat[i * inner_m + j] + cs[i] * h_mat[(i + 1) * inner_m + j]
      h_mat[i * inner_m + j] = t
    }

    let ha = h_mat[j * inner_m + j]
    let hb = h_mat[(j + 1) * inner_m + j]
    let denom = (ha * ha + hb * hb).sqrt()
    if denom < 1.0e-30 {
      cs[j] = 1.0
      sn[j] = 0.0
    } else {
      cs[j] = ha / denom
      sn[j] = hb / denom
    }
    h_mat[j * inner_m + j] = cs[j] * ha + sn[j] * hb
    h_mat[(j + 1) * inner_m + j] = 0.0

    let gj = g_vec[j]
    g_vec[j] = cs[j] * gj
    g_vec[j + 1] = -sn[j] * gj

    steps_done = j + 1
    if abs_f64(g_vec[j + 1]) <= 0.05 * beta || h_next <= 1.0e-14 {
      break
    }
  }

  let y_sol = FixedArray::make(steps_done, 0.0)
  let mut i = steps_done - 1
  while i >= 0 {
    let mut sum = g_vec[i]
    for col = i + 1; col < steps_done; col = col + 1 {
      sum = sum - h_mat[i * inner_m + col] * y_sol[col]
    }
    let diag = h_mat[i * inner_m + i]
    y_sol[i] = if abs_f64(diag) > 1.0e-30 { sum / diag } else { 0.0 }
    i = i - 1
  }

  for j = 0; j < steps_done; j = j + 1 {
    axpy_vec(y_sol[j], z_basis[j], t_out, n)
  }
  project_perp(t_out, u, locked, num_locked, n)
  steps_done
}
