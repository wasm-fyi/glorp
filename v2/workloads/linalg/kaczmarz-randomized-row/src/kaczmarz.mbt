pub struct KaczmarzResult {
  x : FixedArray[Double]
  init_cheb : Double
  final_cheb : Double
  final_l2 : Double
  steps_used : Int
}

fn abs_f64(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

/// Evaluates Chebyshev (L-infinity) and Euclidean (L2) residuals of A * x - b.
pub fn eval_residuals(a : SparseRows, b : FixedArray[Double], x : FixedArray[Double]) -> (Double, Double) {
  let mut cheb = 0.0
  let mut l2_sq = 0.0
  for i = 0; i < a.m; i = i + 1 {
    let start = a.row_ptr[i]
    let end = a.row_ptr[i + 1]
    let mut ax = 0.0
    for k = start; k < end; k = k + 1 {
      ax = ax + a.values[k] * x[a.col_idx[k]]
    }
    let r = b[i] - ax
    let ar = abs_f64(r)
    if ar > cheb {
      cheb = ar
    }
    l2_sq = l2_sq + r * r
  }
  (cheb, l2_sq.sqrt())
}

/// Solves A * x = b via Randomized Kaczmarz row-action projections sampled from
/// the squared-row-norm alias table (`||a_i||_2^2 / ||A||_F^2`).
pub fn solve_randomized_kaczmarz(
  a : SparseRows,
  b : FixedArray[Double],
  tbl : AliasTable,
  max_steps : Int,
  check_interval : Int,
  tol_cheb : Double,
  omega : Double,
  seed : UInt64
) -> KaczmarzResult {
  let x = FixedArray::make(a.n, 0.0)
  let (init_cheb, _) = eval_residuals(a, b, x)

  let mut rng = seed
  let mut steps_used = 0
  let mut final_cheb = init_cheb
  let mut final_l2 = 0.0

  for step = 1; step <= max_steps; step = step + 1 {
    let (row, next_rng) = sample_alias(tbl, rng)
    rng = next_rng

    let start = a.row_ptr[row]
    let end = a.row_ptr[row + 1]
    let mut ax = 0.0
    for k = start; k < end; k = k + 1 {
      ax = ax + a.values[k] * x[a.col_idx[k]]
    }
    let nrm2 = a.row_norm2_sq[row]
    if nrm2 > 1.0e-30 {
      let alpha = omega * (b[row] - ax) / nrm2
      for k = start; k < end; k = k + 1 {
        let c = a.col_idx[k]
        x[c] = x[c] + alpha * a.values[k]
      }
    }

    steps_used = step
    if step % check_interval == 0 || step == max_steps {
      let (cheb, l2) = eval_residuals(a, b, x)
      final_cheb = cheb
      final_l2 = l2
      if cheb <= tol_cheb {
        break
      }
    }
  }

  { x, init_cheb, final_cheb, final_l2, steps_used }
}
