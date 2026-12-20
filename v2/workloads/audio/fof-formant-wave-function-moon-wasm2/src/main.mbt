fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let mut z = h ^ v
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn benchmark() -> UInt64 {
  let total_samples = 8192

  // 4-voice operatic choir (Soprano, Alto, Tenor, Bass)
  let soprano = FofVoice::new(523.25, true, 5.6, 0.012)
  let alto = FofVoice::new(349.23, true, 5.1, 0.010)
  let tenor = FofVoice::new(220.00, false, 4.8, 0.009)
  let bass = FofVoice::new(130.81, false, 4.3, 0.008)

  let sop_a = get_vowel_preset(true, 0)
  let sop_e = get_vowel_preset(true, 1)
  let sop_i = get_vowel_preset(true, 2)
  let sop_u = get_vowel_preset(true, 3)

  let low_a = get_vowel_preset(false, 0)
  let low_o = get_vowel_preset(false, 1)
  let low_e = get_vowel_preset(false, 2)

  let mut h = 14695981039346656037UL
  let mut energy = 0.0

  for n = 0; n < total_samples; n = n + 1 {
    // Interpolate vowel trajectory across the phrase:
    //   0..2047:   /a/ -> /e/
    //   2048..4095: /e/ -> /i/
    //   4096..6143: /i/ -> /u/
    //   6144..8191: /u/ -> /a/
    let seg = n / 2048
    let frac = (n % 2048).to_double() / 2048.0

    let v_sop = if seg == 0 {
      lerp_vowel(sop_a, sop_e, frac)
    } else if seg == 1 {
      lerp_vowel(sop_e, sop_i, frac)
    } else if seg == 2 {
      lerp_vowel(sop_i, sop_u, frac)
    } else {
      lerp_vowel(sop_u, sop_a, frac)
    }

    let v_low = if seg == 0 {
      lerp_vowel(low_a, low_e, frac)
    } else if seg == 1 {
      lerp_vowel(low_e, low_o, frac)
    } else if seg == 2 {
      lerp_vowel(low_o, low_a, frac)
    } else {
      lerp_vowel(low_a, low_o, frac)
    }

    let s1 = step_voice_sample(soprano, v_sop, n, false)
    let s2 = step_voice_sample(alto, v_sop, n, true)
    let s3 = step_voice_sample(tenor, v_low, n, true)
    let s4 = step_voice_sample(bass, v_low, n, false)

    let mix = 0.28 * s1 + 0.26 * s2 + 0.24 * s3 + 0.22 * s4
    energy = energy + mix * mix

    if (n & 3) == 0 {
      let q = (mix * 4096.0).to_int64()
      h = (h ^ q.reinterpret_as_uint64()) * 1099511628211UL
    }
  }

  h = fnv_mix(h, soprano.spawned_total.to_uint64())
  h = fnv_mix(h, alto.spawned_total.to_uint64())
  h = fnv_mix(h, tenor.spawned_total.to_uint64())
  h = fnv_mix(h, bass.spawned_total.to_uint64())
  h = fnv_mix(h, (soprano.peak_active + bass.peak_active).to_uint64())
  h = fnv_mix(h, (energy * 100.0).to_int64().reinterpret_as_uint64())
  h
}
