// ============================================================================
// Box-Constrained Simplex Projection & Tracking-Error QP Solver
// ============================================================================

// Project vector v onto capped simplex: { w : sum(w) = 1, lower[i] <= w[i] <= upper[i] }
// via bisection on Lagrange multiplier lambda: w[i] = clamp(v[i] - lambda, lower[i], upper[i])
fn project_capped_simplex(
  v : Array[Double],
  lower : Array[Double],
  upper : Array[Double]
) -> Array[Double] {
  let n = v.length()
  let mut lo = -10.0
  let mut hi = 10.0
  for iter = 0; iter < 54; iter = iter + 1 {
    let mid = 0.5 * (lo + hi)
    let mut s = 0.0
    for i = 0; i < n; i = i + 1 {
      let x = v[i] - mid
      let c = if x < lower[i] {
        lower[i]
      } else if x > upper[i] {
        upper[i]
      } else {
        x
      }
      s = s + c
    }
    if s > 1.0 {
      lo = mid
    } else {
      hi = mid
    }
  }
  let lam = 0.5 * (lo + hi)
  let out : Array[Double] = Array::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let x = v[i] - lam
    out[i] = if x < lower[i] {
      lower[i]
    } else if x > upper[i] {
      upper[i]
    } else {
      x
    }
  }
  out
}

fn eval_tracking_error_bps(
  w : Array[Double],
  w_bench : Array[Double],
  cov : Array[Array[Double]]
) -> Double {
  let n = w.length()
  let mut var_te = 0.0
  for i = 0; i < n; i = i + 1 {
    let di = w[i] - w_bench[i]
    let row = cov[i]
    let mut s = 0.0
    for j = 0; j < n; j = j + 1 {
      s = s + row[j] * (w[j] - w_bench[j])
    }
    var_te = var_te + di * s
  }
  if var_te <= 0.0 {
    0.0
  } else {
    @math.pow(var_te, 0.5) * 10000.0
  }
}

// Solve tracking-error minimization QP with wash-sale upper bounds and
// unrealized-gain lock-in lower bounds using FISTA / Nesterov accelerated PGD
// and a typed-function-reference penalty callback.
fn solve_rebalance_qp(
  w_post_harvest : Array[Double],
  w_bench : Array[Double],
  cov : Array[Array[Double]],
  lower : Array[Double],
  upper : Array[Double],
  turnover_pen : Double,
  tax_penalty_fn : (Int, Double) -> Double
) -> Array[Double] {
  let n = w_post_harvest.length()
  let mut x = project_capped_simplex(w_post_harvest, lower, upper)
  let mut y = x.copy()
  let mut t = 1.0
  let step = 0.45

  for iter = 0; iter < 65; iter = iter + 1 {
    let grad : Array[Double] = Array::make(n, 0.0)
    for i = 0; i < n; i = i + 1 {
      let row = cov[i]
      let mut g = 0.0
      for j = 0; j < n; j = j + 1 {
        g = g + 2.0 * row[j] * (y[j] - w_bench[j])
      }
      // Smooth Huber-like turnover & embedded-gain penalty via typed closure
      let dw = y[i] - w_post_harvest[i]
      let huber = dw / @math.pow(dw * dw + 1.0e-8, 0.5)
      g = g + turnover_pen * huber + tax_penalty_fn(i, dw)
      grad[i] = g
    }

    let z : Array[Double] = Array::make(n, 0.0)
    for i = 0; i < n; i = i + 1 {
      z[i] = y[i] - step * grad[i]
    }
    let x_next = project_capped_simplex(z, lower, upper)
    let t_next = 0.5 * (1.0 + @math.pow(1.0 + 4.0 * t * t, 0.5))
    let mom = (t - 1.0) / t_next
    let y_next : Array[Double] = Array::make(n, 0.0)
    for i = 0; i < n; i = i + 1 {
      y_next[i] = x_next[i] + mom * (x_next[i] - x[i])
    }
    x = x_next
    y = y_next
    t = t_next
  }
  x
}
