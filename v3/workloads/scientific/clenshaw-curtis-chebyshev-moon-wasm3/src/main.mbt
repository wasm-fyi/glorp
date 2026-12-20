fn eval_integrand(id : Int, x : Double) -> Double {
  match id {
    0 => 1.0 / (1.0 + 25.0 * x * x) // Runge function on [-1, 1]
    1 => fast_cos(12.0 * x) * fast_exp(-x * x) // Oscillatory Gaussian on [-2, 2]
    2 => fast_exp(fast_cos(x)) // Smooth periodic exp(cos x) on [0, pi]
    3 => (x + 1.5).sqrt() * fast_sin(3.0 * x) // Algebraic-trig on [-1, 1]
    _ => fast_log1p(x + 0.0001) * fast_cos(x) // Near-endpoint steep gradient on [0, 2]
  }
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  let s = v * scale
  let q = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  q.reinterpret_as_uint64()
}

// Nested Clenshaw-Curtis quadrature doubling N = 16 -> 32 -> 64 -> 128 -> 256,
// reusing previous function evaluations at even indices.
fn nested_clenshaw_curtis(
  id : Int,
  a : Double,
  b : Double,
  tol : Double
) -> (Double, Double, Int, Double) {
  let half_len = 0.5 * (b - a)
  let mid = 0.5 * (a + b)

  let mut n = 16
  let mut samples = FixedArray::make(n + 1, 0.0)
  for j = 0; j <= n; j = j + 1 {
    let u = fast_cos(PI * j.to_double() / n.to_double())
    samples[j] = eval_integrand(id, mid + half_len * u)
  }
  let (init_val, _) = dct_chebyshev_integral(samples, n)
  let mut prev_val = init_val * half_len

  let mut final_val = prev_val
  let mut err_est = 1.0
  let mut final_n = n
  let mut weight_diff = 0.0

  while n < 256 {
    let next_n = n * 2
    let next_samples = FixedArray::make(next_n + 1, 0.0)
    // Reuse even-indexed evaluations from nested level N
    for j = 0; j <= n; j = j + 1 {
      next_samples[2 * j] = samples[j]
    }
    // Evaluate only odd-indexed new nodes
    for j = 1; j < next_n; j = j + 2 {
      let u = fast_cos(PI * j.to_double() / next_n.to_double())
      next_samples[j] = eval_integrand(id, mid + half_len * u)
    }

    let (spec_i, coeffs) = dct_chebyshev_integral(next_samples, next_n)
    let cur_val = spec_i * half_len

    // Cross-check spectral DCT integral against explicit Waldvogel quadrature weights
    let (_nodes, weights) = clenshaw_curtis_weights(next_n)
    let mut dot_val = 0.0
    for j = 0; j <= next_n; j = j + 1 {
      dot_val = dot_val + weights[j] * next_samples[j]
    }
    dot_val = dot_val * half_len
    weight_diff = (cur_val - dot_val).abs()

    err_est = (cur_val - prev_val).abs()
    let tail_est = coeffs[next_n].abs() + coeffs[next_n - 1].abs()
    let _ = tail_est
    final_val = cur_val
    final_n = next_n
    samples = next_samples
    prev_val = cur_val
    n = next_n

    if err_est <= tol && n >= 64 {
      break
    }
  }

  (final_val, err_est, final_n, weight_diff)
}

pub fn benchmark() -> UInt64 {
  let cases : Array[(Int, Double, Double, Double)] = [
    (0, -1.0, 1.0, 1.0e-12),
    (1, -2.0, 2.0, 1.0e-12),
    (2, 0.0, PI, 1.0e-12),
    (3, -1.0, 1.0, 1.0e-12),
    (4, 0.0, 2.0, 1.0e-11),
  ]

  let mut h = 14695981039346656037UL
  for c = 0; c < cases.length(); c = c + 1 {
    let (id, a, b, tol) = cases[c]
    let (val, err_est, n_used, w_diff) = nested_clenshaw_curtis(id, a, b, tol)
    if w_diff > 1.0e-11 {
      return 0xDEAD0000UL | c.to_uint64()
    }
    h = fnv1a_u64(h, id.to_uint64())
    h = fnv1a_u64(h, n_used.to_uint64())
    h = fnv1a_u64(h, quant_f64(val, 1.0e11))
    h = fnv1a_u64(h, quant_f64(err_est, 1.0e12))
  }
  h
}
