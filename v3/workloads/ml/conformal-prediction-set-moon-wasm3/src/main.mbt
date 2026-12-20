fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv1a_u64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

fn uniform01(rng_val : UInt64) -> Double {
  (rng_val >> 11).to_double() / 9007199254740992.0
}

fn synth_dataset(
  n_samples : Int,
  num_classes : Int,
  seed_in : UInt64,
) -> (FixedArray[Double], FixedArray[Int], FixedArray[Double]) {
  let logits = FixedArray::make(n_samples * num_classes, 0.0)
  let labels = FixedArray::make(n_samples, 0)
  let u_rands = FixedArray::make(n_samples, 0.0)
  let mut rng = seed_in

  for i = 0; i < n_samples; i = i + 1 {
    rng = splitmix64(rng)
    let regime = i % 3 // 0: confident, 1: ambiguous top-2/3, 2: noisy/tail
    let base_cls = (rng % num_classes.to_uint64()).to_int()
    let off = i * num_classes

    for c = 0; c < num_classes; c = c + 1 {
      rng = splitmix64(rng)
      let noise = (uniform01(rng) - 0.5) * 1.4
      logits[off + c] = noise
    }

    if regime == 0 {
      logits[off + base_cls] = logits[off + base_cls] + 4.8
      labels[i] = base_cls
    } else if regime == 1 {
      let alt1 = (base_cls + 1) % num_classes
      let alt2 = (base_cls + 2) % num_classes
      logits[off + base_cls] = logits[off + base_cls] + 2.6
      logits[off + alt1] = logits[off + alt1] + 2.4
      logits[off + alt2] = logits[off + alt2] + 1.8
      rng = splitmix64(rng)
      let pick = (rng % 10UL).to_int()
      labels[i] = if pick < 5 {
        base_cls
      } else if pick < 8 {
        alt1
      } else {
        alt2
      }
    } else {
      let alt = (base_cls + 5) % num_classes
      logits[off + base_cls] = logits[off + base_cls] + 1.5
      logits[off + alt] = logits[off + alt] + 1.2
      rng = splitmix64(rng)
      let pick = (rng % 10UL).to_int()
      labels[i] = if pick < 5 {
        base_cls
      } else if pick < 8 {
        alt
      } else {
        (base_cls + 9) % num_classes
      }
    }

    rng = splitmix64(rng)
    u_rands[i] = uniform01(rng)
  }

  (logits, labels, u_rands)
}

fn verify_kat() -> UInt64 {
  // 1. Finite-sample quantile check on 10 sorted values: 0.1..1.0 at alpha=0.10
  // ceil(11 * 0.9) = ceil(9.9) = 10 -> index 9 -> 1.0
  let s = FixedArray::make(10, 0.0)
  for i = 0; i < 10; i = i + 1 {
    s[i] = (9 - i + 1).to_double() * 0.1
  }
  let q = finite_sample_quantile(s, 10, 0.10)
  if (q - 1.0).abs() > 1.0e-9 {
    return 0xDEAD0001UL
  }
  // At alpha=0.20: ceil(11 * 0.8) = ceil(8.8) = 9 -> index 8 -> 0.9
  let q2 = finite_sample_quantile(s, 10, 0.20)
  if (q2 - 0.9).abs() > 1.0e-9 {
    return 0xDEAD0002UL
  }

  // 2. Softmax unit sum check
  let test_l = FixedArray::make(8, 0.0)
  for i = 0; i < 8; i = i + 1 {
    test_l[i] = i.to_double() * 0.4
  }
  let p = softmax_row(test_l, 0, 8, 1.2)
  let mut psum = 0.0
  for i = 0; i < 8; i = i + 1 {
    psum = psum + p[i]
  }
  if (psum - 1.0).abs() > 1.0e-9 {
    return 0xDEAD0003UL
  }
  0UL
}

pub fn benchmark() -> UInt64 {
  let err = verify_kat()
  if err != 0UL {
    return err
  }

  let num_classes = 32
  let n_cal = 512
  let n_test = 256

  let (cal_logits, cal_labels, cal_u) = synth_dataset(n_cal, num_classes, 0xC04F043A10000001UL)
  let (test_logits, test_labels, test_u) = synth_dataset(n_test, num_classes, 0xC04F043A20000002UL)

  let cal_probs : Array[FixedArray[Double]] = []
  for i = 0; i < n_cal; i = i + 1 {
    cal_probs.push(softmax_row(cal_logits, i * num_classes, num_classes, 1.15))
  }
  let test_probs : Array[FixedArray[Double]] = []
  for i = 0; i < n_test; i = i + 1 {
    test_probs.push(softmax_row(test_logits, i * num_classes, num_classes, 1.15))
  }

  let alphas : FixedArray[Double] = [0.05, 0.10, 0.20]
  let mut h = 14695981039346656037UL

  // Compare LAC, APS, and RAPS across all three coverage levels
  for a_idx = 0; a_idx < 3; a_idx = a_idx + 1 {
    let alpha = alphas[a_idx]

    // 1. LAC (1 - pi_y)
    let lac_scores = FixedArray::make(n_cal, 0.0)
    for i = 0; i < n_cal; i = i + 1 {
      lac_scores[i] = 1.0 - cal_probs[i][cal_labels[i]]
    }
    let q_lac = finite_sample_quantile(lac_scores, n_cal, alpha)
    let mut lac_cov = 0
    let mut lac_size = 0
    for i = 0; i < n_test; i = i + 1 {
      let mut sz = 0
      let mut hit = false
      for c = 0; c < num_classes; c = c + 1 {
        if 1.0 - test_probs[i][c] <= q_lac {
          sz = sz + 1
          if c == test_labels[i] {
            hit = true
          }
        }
      }
      if hit {
        lac_cov = lac_cov + 1
      }
      lac_size = lac_size + sz
    }

    // 2. APS (lam_reg = 0.0)
    let aps_scores = FixedArray::make(n_cal, 0.0)
    for i = 0; i < n_cal; i = i + 1 {
      aps_scores[i] = compute_raps_score(
        cal_probs[i], num_classes, cal_labels[i], cal_u[i], 0.0, 3
      )
    }
    let q_aps = finite_sample_quantile(aps_scores, n_cal, alpha)
    let mut aps_cov = 0
    let mut aps_size = 0
    for i = 0; i < n_test; i = i + 1 {
      let set = predict_raps_set(test_probs[i], num_classes, q_aps, test_u[i], 0.0, 3)
      aps_size = aps_size + set.length()
      for j = 0; j < set.length(); j = j + 1 {
        h = fnv1a_u64(h, set[j].to_uint64())
        if set[j] == test_labels[i] {
          aps_cov = aps_cov + 1
        }
      }
    }

    // 3. RAPS (lam_reg = 0.05, k_reg = 3)
    let raps_scores = FixedArray::make(n_cal, 0.0)
    for i = 0; i < n_cal; i = i + 1 {
      raps_scores[i] = compute_raps_score(
        cal_probs[i], num_classes, cal_labels[i], cal_u[i], 0.05, 3
      )
    }
    let q_raps = finite_sample_quantile(raps_scores, n_cal, alpha)
    let mut raps_cov = 0
    let mut raps_size = 0
    for i = 0; i < n_test; i = i + 1 {
      let set = predict_raps_set(test_probs[i], num_classes, q_raps, test_u[i], 0.05, 3)
      raps_size = raps_size + set.length()
      for j = 0; j < set.length(); j = j + 1 {
        if set[j] == test_labels[i] {
          raps_cov = raps_cov + 1
        }
      }
    }

    // KAT check: split conformal empirical coverage must stay near 1 - alpha
    let min_cov = ((1.0 - alpha - 0.07) * n_test.to_double()).to_int()
    if aps_cov < min_cov || raps_cov < min_cov {
      return 0xDEAD0100UL + a_idx.to_uint64()
    }
    // RAPS regularization should shrink or match average set size vs unregularized APS
    if raps_size > aps_size + n_test / 10 {
      return 0xDEAD0200UL + a_idx.to_uint64()
    }

    h = fnv1a_u64(h, (q_lac * 1000000.0 + 0.5).to_int64().reinterpret_as_uint64())
    h = fnv1a_u64(h, (q_aps * 1000000.0 + 0.5).to_int64().reinterpret_as_uint64())
    h = fnv1a_u64(h, (q_raps * 1000000.0 + 0.5).to_int64().reinterpret_as_uint64())
    h = fnv1a_u64(h, lac_cov.to_uint64() * 10000UL + lac_size.to_uint64())
    h = fnv1a_u64(h, aps_cov.to_uint64() * 10000UL + aps_size.to_uint64())
    h = fnv1a_u64(h, raps_cov.to_uint64() * 10000UL + raps_size.to_uint64())
  }

  h
}
