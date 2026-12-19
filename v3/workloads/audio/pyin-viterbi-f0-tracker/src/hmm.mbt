///| WasmGC HMM Pitch-State Trellis & Viterbi F0 Decoder.
/// 120 log-frequency pitch bins (50 Hz .. 800 Hz, 48 steps per octave = 25 cents/bin)
/// + 120 paired unvoiced shadow states = 240 total HMM states.

extern "wasm" fn pyin_viterbi_gate_hinted(
  rms_q : Int,
  cmndf_q : Int,
  jump_q : Int
) -> Int = "pyin_hints" "pyin_viterbi_gate_hinted"

pub let num_bins : Int = 120
pub let num_states : Int = 240  // 0..119 voiced, 120..239 unvoiced
pub let base_freq_hz : Double = 50.0
pub let bins_per_octave : Double = 30.0 // 40 cents per bin -> 4 octaves = 120 bins (50..800 Hz)

pub(all) struct TrellisCell {
  mut log_prob : Double
  mut back_state : Int
  mut obs_cmndf : Double
}

pub(all) struct ViterbiOutput {
  f0_hz : Array[Double]
  voiced : Array[Bool]
  total_log_prob : Double
  octave_jumps : Int
}

pub fn bin_to_freq(bin : Int) -> Double {
  base_freq_hz * pow2_d(bin.to_double() / bins_per_octave)
}

pub fn freq_to_bin(freq : Double) -> Int {
  let b = (bins_per_octave * log2_d(clamp_d(freq, 50.0, 800.0) / base_freq_hz) + 0.5).to_int()
  if b < 0 { 0 } else if b >= num_bins { num_bins - 1 } else { b }
}

/// Build emission log-likelihood vector of length `num_states` for one YinFrame.
fn compute_emissions(frame : YinFrame) -> (Array[Double], Array[Double]) {
  let emit = Array::make(num_states, -22.0)
  let best_cmndf = Array::make(num_bins, 1.0)
  let bin_prob = Array::make(num_bins, 1.0e-9)

  for c = 0; c < frame.candidates.length(); c = c + 1 {
    let cand = frame.candidates[c]
    let center_bin = freq_to_bin(cand.freq_hz)
    // Spread observation likelihood across +/- 2 bins (Gaussian smoothing)
    for d = -2; d <= 2; d = d + 1 {
      let b = center_bin + d
      if b >= 0 && b < num_bins {
        let w = if d == 0 { 0.60 } else if d == -1 || d == 1 { 0.16 } else { 0.04 }
        bin_prob[b] = bin_prob[b] + cand.prob * w
        if cand.cmndf < best_cmndf[b] {
          best_cmndf[b] = cand.cmndf
        }
      }
    }
  }

  let rms_q = (frame.rms_energy * 1000.0).to_int()
  let uv_log = ln_d(clamp_d(frame.unvoiced_prob, 0.01, 0.99))

  for b = 0; b < num_bins; b = b + 1 {
    let p_v = clamp_d(bin_prob[b], 1.0e-9, 1.0)
    emit[b] = ln_d(p_v)
    // Unvoiced shadow state prefers silence/high-aperiodicity frames
    emit[num_bins + b] = uv_log - ln_d(num_bins.to_double())
  }

  // Trigger WAT branch-hinted & call_ref gate on top candidate for diagnostic pruning
  if frame.candidates.length() > 0 {
    let c0 = frame.candidates[0]
    let cm_q = (c0.cmndf * 1024.0).to_int()
    let gate = pyin_viterbi_gate_hinted(rms_q, cm_q, 16)
    if gate == 0 {
      for b = 0; b < num_bins; b = b + 1 {
        emit[b] = emit[b] - 8.0
      }
    }
  }
  (emit, best_cmndf)
}

pub fn run_viterbi_hmm(frames : Array[YinFrame]) -> ViterbiOutput {
  let n_frames = frames.length()
  let trellis : Array[Array[TrellisCell]] = []

  let log_p_vv = ln_d(0.95)
  let log_p_vu = ln_d(0.05)
  let log_p_uu = ln_d(0.92)
  let log_p_uv = ln_d(0.08)

  // Precompute Gaussian pitch transition penalty for bin delta |b_cur - b_prev| <= 18
  let max_jump = 18
  let trans_lut = Array::make(max_jump + 1, -40.0)
  let mut trans_norm = 0.0
  let sigma_bins = 2.8 // ~1.12 semitones std-dev per 11.6ms hop
  let weights = Array::make(max_jump + 1, 0.0)
  for d = 0; d <= max_jump; d = d + 1 {
    let w = exp_d(-0.5 * (d.to_double() * d.to_double()) / (sigma_bins * sigma_bins))
    weights[d] = w
    trans_norm = trans_norm + (if d == 0 { w } else { 2.0 * w })
  }
  for d = 0; d <= max_jump; d = d + 1 {
    trans_lut[d] = ln_d(weights[d] / trans_norm)
  }

  // Initial trellis column t = 0
  let (emit0, cm0) = compute_emissions(frames[0])
  let init_log = -ln_d(num_states.to_double())
  let col0 : Array[TrellisCell] = []
  for s = 0; s < num_states; s = s + 1 {
    let cm = if s < num_bins { cm0[s] } else { 1.0 }
    col0.push({ log_prob: init_log + emit0[s], back_state: -1, obs_cmndf: cm })
  }
  trellis.push(col0)

  // Forward Viterbi dynamic programming pass
  for t = 1; t < n_frames; t = t + 1 {
    let prev_col = trellis[t - 1]
    let (emit_t, cm_t) = compute_emissions(frames[t])
    let rms_q = (frames[t].rms_energy * 1000.0).to_int()
    let cur_col : Array[TrellisCell] = []

    // Pre-find best unvoiced state & best overall voiced state for cross-transitions
    let mut best_u_state = num_bins
    let mut best_u_val = prev_col[num_bins].log_prob
    let mut best_v_state = 0
    let mut best_v_val = prev_col[0].log_prob
    for b = 1; b < num_bins; b = b + 1 {
      if prev_col[b].log_prob > best_v_val {
        best_v_val = prev_col[b].log_prob
        best_v_state = b
      }
      if prev_col[num_bins + b].log_prob > best_u_val {
        best_u_val = prev_col[num_bins + b].log_prob
        best_u_state = num_bins + b
      }
    }

    // Voiced states 0..num_bins-1
    for b = 0; b < num_bins; b = b + 1 {
      let mut best_prev = best_u_state
      let mut best_score = best_u_val + log_p_uv

      let lo = if b - max_jump > 0 { b - max_jump } else { 0 }
      let hi = if b + max_jump < num_bins - 1 { b + max_jump } else { num_bins - 1 }
      for pb = lo; pb <= hi; pb = pb + 1 {
        let d = if b >= pb { b - pb } else { pb - b }
        let sc = prev_col[pb].log_prob + log_p_vv + trans_lut[d]
        if sc > best_score {
          best_score = sc
          best_prev = pb
        }
      }

      // Apply WAT branch-hinted octave-jump gate when candidate jumps sharply
      let cm_q = (cm_t[b] * 1024.0).to_int()
      let jump_semitones_q16 = if best_prev < num_bins {
        let db = if b >= best_prev { b - best_prev } else { best_prev - b }
        (db * 12 * 16) / 30
      } else {
        0
      }
      let prior_adj = pyin_viterbi_gate_hinted(rms_q, cm_q, jump_semitones_q16)
      let adj_bonus = if prior_adj > 0 { (prior_adj - 512).to_double() * 0.0005 } else { 0.0 }

      cur_col.push({
        log_prob: best_score + emit_t[b] + adj_bonus,
        back_state: best_prev,
        obs_cmndf: cm_t[b],
      })
    }

    // Unvoiced shadow states num_bins..num_states-1
    for b = 0; b < num_bins; b = b + 1 {
      // Transition from same-bin unvoiced or cross from best voiced
      let stay_u = prev_col[num_bins + b].log_prob + log_p_uu
      let from_v = best_v_val + log_p_vu - ln_d(num_bins.to_double())
      let (best_prev, best_score) = if stay_u >= from_v {
        (num_bins + b, stay_u)
      } else {
        (best_v_state, from_v)
      }
      cur_col.push({
        log_prob: best_score + emit_t[num_bins + b],
        back_state: best_prev,
        obs_cmndf: 1.0,
      })
    }

    trellis.push(cur_col)
  }

  // Backtrack optimal state sequence
  let last_col = trellis[n_frames - 1]
  let mut best_end_state = 0
  let mut best_end_prob = last_col[0].log_prob
  for s = 1; s < num_states; s = s + 1 {
    if last_col[s].log_prob > best_end_prob {
      best_end_prob = last_col[s].log_prob
      best_end_state = s
    }
  }

  let path_states = Array::make(n_frames, 0)
  let mut cur_s = best_end_state
  for t = n_frames - 1; t >= 0; t = t - 1 {
    path_states[t] = cur_s
    cur_s = trellis[t][cur_s].back_state
    if cur_s < 0 && t > 0 {
      cur_s = 0
    }
  }

  let f0_hz = Array::make(n_frames, 0.0)
  let voiced = Array::make(n_frames, false)
  let mut octave_jumps = 0
  let mut prev_voiced_f0 = 0.0

  for t = 0; t < n_frames; t = t + 1 {
    let st = path_states[t]
    if st < num_bins {
      voiced[t] = true
      let f = bin_to_freq(st)
      f0_hz[t] = f
      if prev_voiced_f0 > 0.0 {
        let ratio = f / prev_voiced_f0
        if ratio > 1.75 || ratio < 0.57 {
          octave_jumps = octave_jumps + 1
        }
      }
      prev_voiced_f0 = f
    } else {
      voiced[t] = false
      f0_hz[t] = 0.0
    }
  }

  { f0_hz, voiced, total_log_prob: best_end_prob, octave_jumps }
}
