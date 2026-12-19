/// Synthesizes deterministic HMM corpora, runs Viterbi, verifies scaled vs
/// log-domain Forward-Backward equivalence, and trains Baum-Welch EM.

fn sample_categorical(
  cdf_base : FixedArray[Double],
  offset : Int,
  len : Int,
  rng : UInt64,
) -> (Int, UInt64) {
  let next_rng = mix64(rng)
  let u = (next_rng >> 11).to_double() / 9007199254740992.0
  let mut acc = 0.0
  for k = 0; k < len - 1; k = k + 1 {
    acc = acc + cdf_base[offset + k]
    if u < acc {
      return (k, next_rng)
    }
  }
  (len - 1, next_rng)
}

fn generate_sequences(
  truth : Hmm,
  num_seqs : Int,
  seq_len : Int,
  seed : UInt64,
) -> (Array[FixedArray[Int]], Array[FixedArray[Int]]) {
  let obs_seqs : Array[FixedArray[Int]] = []
  let state_seqs : Array[FixedArray[Int]] = []
  let mut rng = seed
  let n = truth.n_states
  let m = truth.n_obs

  for _s = 0; _s < num_seqs; _s = _s + 1 {
    let obs = FixedArray::make(seq_len, 0)
    let st = FixedArray::make(seq_len, 0)
    let (s0, r0) = sample_categorical(truth.pi, 0, n, rng)
    rng = r0
    let (o0, r1) = sample_categorical(truth.emit, s0 * m, m, rng)
    rng = r1
    st[0] = s0
    obs[0] = o0
    for t = 1; t < seq_len; t = t + 1 {
      let prev = st[t - 1]
      let (st_cur, ra) = sample_categorical(truth.trans, prev * n, n, rng)
      rng = ra
      let (o_cur, rb) = sample_categorical(truth.emit, st_cur * m, m, rng)
      rng = rb
      st[t] = st_cur
      obs[t] = o_cur
    }
    obs_seqs.push(obs)
    state_seqs.push(st)
  }
  (obs_seqs, state_seqs)
}

fn build_cpg_truth() -> Hmm {
  let hmm = Hmm::new(4, 4) // States: A+, C+, G+, T+ (or 4 genomic regimes), Obs: A, C, G, T
  hmm.pi[0] = 0.35
  hmm.pi[1] = 0.25
  hmm.pi[2] = 0.25
  hmm.pi[3] = 0.15

  // Sticky CpG island vs background Markov chain
  let trans_vals = [
    0.72, 0.14, 0.08, 0.06,
    0.10, 0.68, 0.16, 0.06,
    0.07, 0.18, 0.66, 0.09,
    0.08, 0.07, 0.11, 0.74,
  ]
  let emit_vals = [
    0.58, 0.14, 0.12, 0.16,
    0.12, 0.56, 0.20, 0.12,
    0.11, 0.22, 0.55, 0.12,
    0.16, 0.12, 0.14, 0.58,
  ]
  for i = 0; i < 16; i = i + 1 {
    hmm.trans[i] = trans_vals[i]
    hmm.emit[i] = emit_vals[i]
  }
  hmm.normalize(1.0e-12)
  hmm
}

fn build_perturbed_hmm(n : Int, m : Int, seed : UInt64) -> Hmm {
  let hmm = Hmm::new(n, m)
  let mut rng = seed
  for i = 0; i < n; i = i + 1 {
    rng = mix64(rng)
    hmm.pi[i] = 0.5 + (rng % 1000UL).to_double() / 1000.0
    for j = 0; j < n; j = j + 1 {
      rng = mix64(rng)
      let diag_boost = if i == j { 1.4 } else { 0.35 }
      hmm.trans[i * n + j] = diag_boost + (rng % 1000UL).to_double() / 1500.0
    }
    for k = 0; k < m; k = k + 1 {
      rng = mix64(rng)
      let peak = if k % n == i { 1.2 } else { 0.3 }
      hmm.emit[i * m + k] = peak + (rng % 1000UL).to_double() / 1500.0
    }
  }
  hmm.normalize(1.0e-12)
  hmm
}

fn build_trajectory_truth() -> Hmm {
  let n = 6
  let m = 16
  let hmm = Hmm::new(n, m)
  for i = 0; i < n; i = i + 1 {
    hmm.pi[i] = if i == 0 { 0.3 } else { 0.7 / (n - 1).to_double() }
    for j = 0; j < n; j = j + 1 {
      let diff = if i >= j { i - j } else { j - i }
      let d = if diff > n / 2 { n - diff } else { diff }
      hmm.trans[i * n + j] = if d == 0 {
        0.65
      } else if d == 1 {
        0.15
      } else {
        0.02
      }
    }
    let center = (i * 16) / n + 1
    for k = 0; k < m; k = k + 1 {
      let dk = (k - center).to_double()
      hmm.emit[i * m + k] = pure_exp(-0.35 * dk * dk) + 0.02
    }
  }
  hmm.normalize(1.0e-12)
  hmm
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL

  // Workload 1: 4-state, 4-symbol CpG regime HMM
  let truth1 = build_cpg_truth()
  let (seqs1, states1) = generate_sequences(truth1, 6, 160, 0x484D4D315F435047UL)
  let ws1 = FbWorkspace::new(160, 4)

  // Verify exact equivalence between log-sum-exp Forward and Rabiner scaled Forward
  for s = 0; s < seqs1.length(); s = s + 1 {
    let ll_log = log_forward_likelihood(truth1, seqs1[s], 160)
    let ll_scl = scaled_forward_backward(truth1, seqs1[s], 160, ws1)
    let diff = if ll_log >= ll_scl { ll_log - ll_scl } else { ll_scl - ll_log }
    if diff > 1.0e-8 {
      return 0xDEAD0001UL | s.to_uint64()
    }
    let (vit_lp, path) = viterbi_decode(truth1, seqs1[s], 160)
    if vit_lp > ll_log + 1.0e-8 {
      return 0xDEAD0010UL | s.to_uint64()
    }
    let mut matches = 0
    for t = 0; t < 160; t = t + 1 {
      if path[t] == states1[s][t] {
        matches = matches + 1
      }
      hash = fnv1a_u64(hash, path[t].to_uint64())
    }
    hash = fnv1a_u64(hash, matches.to_uint64())
    hash = fnv1a_u64(hash, quantize_f64(ll_scl, 1.0e6))
    hash = fnv1a_u64(hash, quantize_f64(vit_lp, 1.0e6))
  }

  // Baum-Welch EM parameter re-estimation on Corpus 1
  let model1 = build_perturbed_hmm(4, 4, 0xB417A01122334455UL)
  let (final_ll1, prev_ll1, mono1) = baum_welch_train(model1, seqs1, 160, 20, 1.0e-4)
  if !mono1 || final_ll1 < prev_ll1 - 1.0e-5 {
    return 0xDEAD0020UL
  }
  hash = fnv1a_u64(hash, quantize_f64(final_ll1, 1.0e6))
  for i = 0; i < 16; i = i + 1 {
    hash = fnv1a_u64(hash, quantize_f64(model1.trans[i], 1.0e7))
    hash = fnv1a_u64(hash, quantize_f64(model1.emit[i], 1.0e7))
  }

  // Workload 2: 6-state, 16-symbol continuous-trajectory quantized HMM
  let truth2 = build_trajectory_truth()
  let (seqs2, _) = generate_sequences(truth2, 6, 128, 0x484D4D325F54524AUL)
  let model2 = build_perturbed_hmm(6, 16, 0xC417B02233445566UL)
  let (final_ll2, prev_ll2, mono2) = baum_welch_train(model2, seqs2, 128, 16, 1.0e-3)
  if !mono2 || final_ll2 < prev_ll2 - 1.0e-5 {
    return 0xDEAD0030UL
  }
  hash = fnv1a_u64(hash, quantize_f64(final_ll2, 1.0e6))

  let ws2 = FbWorkspace::new(128, 6)
  for s = 0; s < seqs2.length(); s = s + 1 {
    let ll2 = scaled_forward_backward(model2, seqs2[s], 128, ws2)
    let (vit2, path2) = viterbi_decode(model2, seqs2[s], 128)
    hash = fnv1a_u64(hash, quantize_f64(ll2, 1.0e6))
    hash = fnv1a_u64(hash, quantize_f64(vit2, 1.0e6))
    for t = 0; t < 128; t = t + 1 {
      hash = fnv1a_u64(hash, path2[t].to_uint64())
    }
  }
  hash
}
