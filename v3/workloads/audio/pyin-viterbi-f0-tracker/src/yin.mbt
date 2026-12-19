///| Probabilistic multi-threshold YIN candidate extraction in WasmGC structs.
pub let sample_rate : Double = 22050.0
pub let frame_len : Int = 1024
pub let half_win : Int = 512
pub let hop_len : Int = 256
pub let tau_min : Int = 26   // ~848 Hz
pub let tau_max : Int = 440  // ~50 Hz
pub let num_thresh : Int = 24

pub(all) struct YinCandidate {
  freq_hz : Double
  tau_frac : Double
  cmndf : Double
  prob : Double
}

pub(all) struct YinFrame {
  candidates : Array[YinCandidate]
  unvoiced_prob : Double
  rms_energy : Double
}

/// Beta(alpha=2, beta=18)-like prior weight across threshold grid [0.02..0.48]
fn beta_prior_weight(m : Int) -> Double {
  let u = (m.to_double() + 0.5) / num_thresh.to_double()
  let mut w = u
  let one_minus = 1.0 - u
  // (1 - u)^10
  for _i = 0; _i < 10; _i = _i + 1 {
    w = w * one_minus
  }
  w
}

/// Parabolic interpolation around discrete lag `tau` in `cmndf` array.
fn parabolic_interp(cmndf : Array[Double], tau : Int) -> Double {
  if tau <= tau_min || tau >= tau_max {
    return tau.to_double()
  }
  let s0 = cmndf[tau - 1]
  let s1 = cmndf[tau]
  let s2 = cmndf[tau + 1]
  let denom = 2.0 * (2.0 * s1 - s2 - s0)
  if abs_d(denom) < 1.0e-12 {
    return tau.to_double()
  }
  let delta = clamp_d((s2 - s0) / denom, -0.5, 0.5)
  tau.to_double() + delta
}

pub fn analyze_yin_frame(samples : Array[Double], offset : Int) -> YinFrame {
  // 1. Frame RMS energy
  let mut sum_sq = 0.0
  for j = 0; j < frame_len; j = j + 1 {
    let s = samples[offset + j]
    sum_sq = sum_sq + s * s
  }
  let rms = (sum_sq / frame_len.to_double()).sqrt()

  let diff = Array::make(tau_max + 1, 0.0)
  let cmndf = Array::make(tau_max + 1, 1.0)

  if rms < 0.005 {
    return { candidates: [], unvoiced_prob: 0.99, rms_energy: rms }
  }

  // 2. Difference function d(tau) and Cumulative Mean Normalized Difference d'(tau)
  let mut running_sum = 0.0
  for tau = 1; tau <= tau_max; tau = tau + 1 {
    let mut d = 0.0
    for j = 0; j < half_win; j = j + 1 {
      let delta = samples[offset + j] - samples[offset + j + tau]
      d = d + delta * delta
    }
    diff[tau] = d
    running_sum = running_sum + d
    if running_sum > 1.0e-12 {
      cmndf[tau] = d * tau.to_double() / running_sum
    } else {
      cmndf[tau] = 1.0
    }
  }

  // 3. Collect all local minima of cmndf in [tau_min..tau_max-1]
  let local_min_taus : Array[Int] = []
  for tau = tau_min + 1; tau < tau_max; tau = tau + 1 {
    if cmndf[tau] < cmndf[tau - 1] && cmndf[tau] <= cmndf[tau + 1] && cmndf[tau] < 0.55 {
      local_min_taus.push(tau)
    }
  }

  if local_min_taus.length() == 0 {
    return { candidates: [], unvoiced_prob: 0.95, rms_energy: rms }
  }

  // 4. Multi-threshold Beta-prior probabilistic YIN weighting
  let cand_probs = Array::make(local_min_taus.length(), 0.0)
  let mut total_prior = 0.0
  let mut voiced_mass = 0.0

  for m = 0; m < num_thresh; m = m + 1 {
    let thr = 0.02 + 0.02 * m.to_double()
    let pw = beta_prior_weight(m)
    total_prior = total_prior + pw

    // Find first local minimum below threshold `thr`, else global minimum
    let mut picked = -1
    for i = 0; i < local_min_taus.length(); i = i + 1 {
      if cmndf[local_min_taus[i]] < thr {
        picked = i
        break
      }
    }
    if picked >= 0 {
      // Boltzmann boost for deeper YIN valleys
      let val = cmndf[local_min_taus[picked]]
      let conf = clamp_d(1.0 - val / (thr + 0.05), 0.1, 1.0)
      cand_probs[picked] = cand_probs[picked] + pw * conf
      voiced_mass = voiced_mass + pw * conf
    }
  }

  let candidates : Array[YinCandidate] = []
  let norm = if total_prior > 1.0e-12 { total_prior } else { 1.0 }
  for i = 0; i < local_min_taus.length(); i = i + 1 {
    let p = cand_probs[i] / norm
    if p > 0.002 {
      let tau = local_min_taus[i]
      let tau_frac = parabolic_interp(cmndf, tau)
      let freq = sample_rate / tau_frac
      if freq >= 50.0 && freq <= 820.0 {
        candidates.push({
          freq_hz: freq,
          tau_frac: tau_frac,
          cmndf: cmndf[tau],
          prob: p,
        })
      }
    }
  }

  let unvoiced_prob = clamp_d(1.0 - (voiced_mass / norm), 0.02, 0.98)
  { candidates, unvoiced_prob, rms_energy: rms }
}
