fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let samples = synthesize_pitch_corpus()
  let yin_frames : Array[YinFrame] = []

  for f = 0; f < num_frames; f = f + 1 {
    yin_frames.push(analyze_yin_frame(samples, f * hop_len))
  }

  let out = run_viterbi_hmm(yin_frames)

  let mut voiced_count = 0
  let mut unvoiced_count = 0
  let mut h : UInt64 = 14695981039346656037UL

  for f = 0; f < num_frames; f = f + 1 {
    let f0 = out.f0_hz[f]
    let v = out.voiced[f]
    if v {
      voiced_count = voiced_count + 1
    } else {
      unvoiced_count = unvoiced_count + 1
    }
    let q_f0 = (f0 * 100.0).to_int64().reinterpret_as_uint64()
    h = mix64(h, q_f0)
    h = mix64(h, if v { 1UL } else { 0UL })
    h = mix64(h, yin_frames[f].candidates.length().to_uint64())
  }

  // Invariant checks: must detect both voiced and unvoiced regions cleanly
  if voiced_count < 20 || unvoiced_count < 4 {
    return 0UL
  }

  let q_ll = (out.total_log_prob * 1000.0).to_int64().reinterpret_as_uint64()
  h = mix64(h, q_ll)
  h = mix64(h, out.octave_jumps.to_uint64())
  h = mix64(h, voiced_count.to_uint64())
  h
}
