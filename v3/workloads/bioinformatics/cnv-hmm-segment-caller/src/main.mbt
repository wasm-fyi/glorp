///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn next_u64(rng : Ref[UInt64]) -> UInt64 {
  let mut x = rng.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  rng.val = x
  x
}

///|
fn next_uniform(rng : Ref[UInt64]) -> Double {
  let u = next_u64(rng) >> 11
  (u.to_double() + 0.5) / 9007199254740992.0
}

///|
fn next_normal(rng : Ref[UInt64]) -> Double {
  let u1 = next_uniform(rng)
  let u2 = next_uniform(rng)
  (-2.0 * @math.ln(u1)).sqrt() * @math.cos(2.0 * @math.PI * u2)
}

///|
fn planted_state_at(bin : Int) -> Int {
  if bin >= 80 && bin < 145 {
    1 // chr1 hemizygous deletion
  } else if bin >= 310 && bin < 395 {
    4 // chr1 gain CN=3
  } else if bin >= 660 && bin < 710 {
    0 // chr2 homozygous deletion
  } else if bin >= 840 && bin < 960 {
    3 // chr2 copy-neutral LOH
  } else if bin >= 1290 && bin < 1370 {
    5 // chr3 high amplification
  } else if bin >= 1520 && bin < 1630 {
    1 // chr3 deletion
  } else if bin >= 1890 && bin < 2010 {
    4 // chr4 gain
  } else if bin >= 2160 && bin < 2240 {
    3 // chr4 CN-LOH
  } else {
    2 // neutral diploid
  }
}

///|
fn clamp_unit(x : Double) -> Double {
  if x < 0.005 {
    0.005
  } else if x > 0.995 {
    0.995
  } else {
    x
  }
}

///|
pub fn benchmark() -> UInt64 {
  let n_bins = 2400
  let model = CnvHmmModel::new()
  let chroms = FixedArray::make(n_bins, 0)
  let gc = FixedArray::make(n_bins, 0.45)
  let log2_raw = FixedArray::make(n_bins, 0.0)
  let log2_corr = FixedArray::make(n_bins, 0.0)
  let bafs = FixedArray::make(n_bins, 0.5)
  let truth = FixedArray::make(n_bins, 2)

  let rng : Ref[UInt64] = { val: 0xC17B_4E55_9A21_7D03UL }

  for i = 0; i < n_bins; i = i + 1 {
    chroms[i] = i / 600
    let gc_val = 0.48 +
      0.16 * @math.sin(i.to_double() * 0.045) +
      0.06 * @math.cos(i.to_double() * 0.19) +
      0.02 * next_normal(rng)
    let gc_c = if gc_val < 0.25 {
      0.25
    } else if gc_val > 0.75 {
      0.75
    } else {
      gc_val
    }
    gc[i] = gc_c

    let st_id = planted_state_at(i)
    truth[i] = st_id
    let st = model.states[st_id]

    // Nonlinear GC wave bias + observation noise
    let dgc = gc_c - 0.46
    let gc_wave = -2.1 * dgc * dgc + 0.34 * @math.sin(8.5 * dgc) + 0.12
    log2_raw[i] = st.mu_log2 + gc_wave + st.sigma_log2 * 0.75 * next_normal(rng)

    let m_idx = (next_u64(rng) % st.baf_modes.length().to_uint64()).to_int()
    bafs[i] = clamp_unit(st.baf_modes[m_idx] + st.sigma_baf * 0.75 * next_normal(rng))
  }

  // Fit GC-LOESS LUT and correct log2 depth
  let lut = GcLoessLut::fit(gc, log2_raw)
  let mut bias_accum = 0.0
  for i = 0; i < n_bins; i = i + 1 {
    let (corr, bias) = lut.correct_bin(gc[i], log2_raw[i])
    log2_corr[i] = corr
    bias_accum = bias_accum + bias
  }
  let global_med = median_center(log2_corr)

  // Decode 6-state CNV Viterbi HMM
  let (path, segments, total_lp) = model.decode_viterbi(chroms, log2_corr, bafs)

  // Evaluate classification concordance against planted ground truth
  let mut exact_bins = 0
  for i = 0; i < n_bins; i = i + 1 {
    if path[i] == truth[i] {
      exact_bins = exact_bins + 1
    }
  }

  let mut digest = 14695981039346656037UL
  digest = mix64(digest, exact_bins.to_uint64())
  digest = mix64(digest, segments.length().to_uint64())
  digest = mix64(digest, (total_lp * 100.0).to_int64().reinterpret_as_uint64())
  digest = mix64(digest, (global_med * 10000.0).to_int64().reinterpret_as_uint64())
  digest = mix64(digest, (bias_accum * 100.0).to_int64().reinterpret_as_uint64())

  for s = 0; s < segments.length(); s = s + 1 {
    let seg = segments[s]
    digest = mix64(digest, seg.chrom.to_uint64())
    digest = mix64(digest, seg.start_bin.to_uint64())
    digest = mix64(digest, seg.end_bin.to_uint64())
    digest = mix64(digest, seg.state.to_uint64())
    digest = mix64(digest, (seg.mean_log2 * 10000.0).to_int64().reinterpret_as_uint64())
    digest = mix64(digest, (seg.mean_dev_baf * 10000.0).to_int64().reinterpret_as_uint64())
    digest = mix64(digest, (seg.llr_score * 100.0).to_int64().reinterpret_as_uint64())
  }
  digest
}
