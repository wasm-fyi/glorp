///| Synthesizes multi-phrase harmonic/vibrato/unvoiced/glissando audio corpus.
pub let num_frames : Int = 40
pub let total_samples : Int = (40 - 1) * 256 + 1024

pub fn synthesize_pitch_corpus() -> Array[Double] {
  let buf = Array::make(total_samples, 0.0)
  let two_pi = 2.0 * pi_val
  let mut phase = 0.0
  let mut rng : UInt = 0x714b9e37U

  for n = 0; n < total_samples; n = n + 1 {
    rng = rng ^ (rng << 13)
    rng = rng ^ (rng >> 17)
    rng = rng ^ (rng << 5)
    let noise = ((rng & 0xffffU).to_int() - 32768).to_double() / 32768.0

    let seg = (n * 4) / total_samples
    let t = n.to_double() / sample_rate

    if seg == 1 {
      // Unvoiced breathy consonant + silence gap
      buf[n] = 0.004 * noise
    } else {
      let f0 = if seg == 0 {
        // 220 Hz A3 with 5 Hz vibrato (+/- 3.5 Hz)
        220.0 + 3.5 * sin_d(two_pi * 5.0 * t)
      } else if seg == 2 {
        // Smooth glissando 146.8 Hz (D3) -> 293.7 Hz (D4)
        146.83 + 146.83 * ((t - 0.25) / 0.13)
      } else {
        // Steady 329.6 Hz (E4) with strong 2nd harmonic (octave-trap test!)
        329.63
      }
      phase = phase + f0 / sample_rate
      if phase >= 1.0 {
        phase = phase - 1.0
      }
      // Strong 2nd & 3rd harmonics to stress octave-disambiguation
      let sig = 0.48 * sin_d(two_pi * phase) +
                0.42 * sin_d(two_pi * 2.0 * phase + 0.3) +
                0.22 * sin_d(two_pi * 3.0 * phase + 0.7) +
                0.03 * noise
      buf[n] = sig
    }
  }
  buf
}
