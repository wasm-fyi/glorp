// ============================================================================
// Exported Benchmark Entrypoint: Exact Linear-Time TreeSHAP Explainer
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn quantize_double(v : Double, scale : Double) -> Int64 {
  if v.is_nan() || v.is_inf() {
    return 0L
  }
  let s = v * scale
  if s >= 0.0 {
    (s + 0.5).to_int64()
  } else {
    (s - 0.5).to_int64()
  }
}

pub fn benchmark() -> UInt64 {
  let num_features = 12
  let num_trees = 16
  let max_depth = 5
  let num_samples = 24

  let trees = build_gbdt_ensemble(num_trees, max_depth, num_features, 0x53484150_74726565UL)
  let rng = SplitMix64::new(0x1122334455667788UL)

  let global_importance : Array[Double] = []
  let phi : Array[Double] = []
  for _f = 0; _f < num_features; _f = _f + 1 {
    global_importance.push(0.0)
    phi.push(0.0)
  }

  let mut hash = 14695981039346656037UL
  let mut max_efficiency_err = 0.0

  for s = 0; s < num_samples; s = s + 1 {
    let x : Array[Double] = []
    for f = 0; f < num_features; f = f + 1 {
      // Inject occasional missing (NaN) values on specific samples to test default routing
      if (s % 6 == 5) && (f == (s % num_features)) {
        x.push(0.0 / 0.0)
      } else {
        x.push(rng.next_range(-2.2, 2.2))
      }
    }

    let pred = predict_ensemble(trees, x)
    let (base_val, shap_total) = explain_ensemble(trees, x, phi)
    let err = (pred - shap_total).abs()
    if err > max_efficiency_err {
      max_efficiency_err = err
    }

    hash = fnv_mix(hash, quantize_double(base_val, 100000.0).reinterpret_as_uint64())
    hash = fnv_mix(hash, quantize_double(pred, 100000.0).reinterpret_as_uint64())

    for f = 0; f < num_features; f = f + 1 {
      global_importance[f] = global_importance[f] + phi[f].abs()
      hash = fnv_mix(hash, quantize_double(phi[f], 100000.0).reinterpret_as_uint64())
    }
  }

  // Verify Shapley efficiency axiom holds tightly across all samples
  if max_efficiency_err >= 1.0e-9 {
    abort("Shapley efficiency axiom violated")
  }
  let buf = @buffer.new(size_hint=256)
  for f = 0; f < num_features; f = f + 1 {
    let mean_imp = global_importance[f] / num_samples.to_double()
    let q = quantize_double(mean_imp, 100000.0)
    buf.write_int64_le(q)
    hash = fnv_mix(hash, q.reinterpret_as_uint64())
  }
  let bytes = buf.to_bytes()
  for b_idx = 0; b_idx < bytes.length(); b_idx = b_idx + 1 {
    hash = fnv_mix(hash, bytes[b_idx].to_uint64())
  }

  hash
}
