pub struct EigenResult {
  lambda : Double
  res_norm : Double
  iters : Int
  eigvec : FixedArray[Double]
}

fn matvec(a : FixedArray[Double], n : Int, x : FixedArray[Double], y : FixedArray[Double]) -> Unit {
  for i = 0; i < n; i = i + 1 {
    let ri = i * n
    let mut sum = 0.0
    for j = 0; j < n; j = j + 1 {
      sum = sum + a[ri + j] * x[j]
    }
    y[i] = sum
  }
}

fn dot(x : FixedArray[Double], y : FixedArray[Double], n : Int) -> Double {
  let mut sum = 0.0
  for i = 0; i < n; i = i + 1 {
    sum = sum + x[i] * y[i]
  }
  sum
}

fn norm2(x : FixedArray[Double], n : Int) -> Double {
  dot(x, x, n).sqrt()
}

pub fn inverse_iteration(
  a : FixedArray[Double],
  n : Int,
  sigma : Double,
  v0 : FixedArray[Double],
  max_iters : Int,
  tol : Double
) -> EigenResult {
  let fac = factor_shifted(a, n, sigma)
  let v = FixedArray::make(n, 0.0)
  let w = FixedArray::make(n, 0.0)
  let av = FixedArray::make(n, 0.0)

  let init_nrm = norm2(v0, n)
  let inv0 = if init_nrm > 1.0e-30 { 1.0 / init_nrm } else { 1.0 }
  for i = 0; i < n; i = i + 1 {
    v[i] = v0[i] * inv0
  }

  let mut lambda = sigma
  let mut res_norm = 1.0e30
  let mut iters = 0

  for it = 0; it < max_iters; it = it + 1 {
    iters = it + 1
    solve_lu(fac, v, w)

    let wnrm = norm2(w, n)
    if wnrm <= 1.0e-30 {
      break
    }

    let align = dot(w, v, n)
    let sign = if align < 0.0 { -1.0 } else { 1.0 }
    let scale = sign / wnrm
    for i = 0; i < n; i = i + 1 {
      v[i] = w[i] * scale
    }

    matvec(a, n, v, av)
    lambda = dot(v, av, n)

    let mut r2 = 0.0
    for i = 0; i < n; i = i + 1 {
      let d = av[i] - lambda * v[i]
      r2 = r2 + d * d
    }
    res_norm = r2.sqrt()
    if res_norm <= tol {
      break
    }
  }

  { lambda, res_norm, iters, eigvec: v }
}
