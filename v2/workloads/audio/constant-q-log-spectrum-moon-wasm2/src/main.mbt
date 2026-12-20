///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn synth_polyphonic_frame(
  re : FixedArray[Double],
  im : FixedArray[Double],
  n_fft : Int,
  fs : Double,
  frame_idx : Int,
) -> Unit {
  let two_pi = 2.0 * @math.PI
  // Ascending musical notes across octaves + overtones
  let base_midi = 36 + (frame_idx * 3) % 24
  let chord = [base_midi, base_midi + 4, base_midi + 7, base_midi + 12]
  for i = 0; i < n_fft; i = i + 1 {
    let t = i.to_double() / fs
    let win = 0.5 * (1.0 - @math.cos((two_pi * i.to_double()) / (n_fft - 1).to_double()))
    let mut sig = 0.0
    for c = 0; c < chord.length(); c = c + 1 {
      let f0 = 440.0 * @math.pow(2.0, (chord[c] - 69).to_double() / 12.0)
      sig = sig + 0.40 * @math.sin(two_pi * f0 * t + frame_idx.to_double() * 0.2)
      if f0 * 2.0 < fs * 0.47 {
        sig = sig + 0.20 * @math.sin(two_pi * f0 * 2.0 * t)
      }
      if f0 * 3.0 < fs * 0.47 {
        sig = sig + 0.11 * @math.cos(two_pi * f0 * 3.0 * t)
      }
    }
    re[i] = sig * win
    im[i] = 0.0
  }
}

///|
pub fn benchmark() -> UInt64 {
  let n_fft = 2048
  let fs = 16000.0
  let f_min = 65.40639132514966 // C2 -> 7 octaves (84 semitones) up to B8
  let n_bins = 84
  let n_frames = 18

  let plan = FftPlan::new(n_fft)
  let kernel = build_cqt_csr_kernel(plan, fs, f_min, n_bins)

  let spec_re = FixedArray::make(n_fft, 0.0)
  let spec_im = FixedArray::make(n_fft, 0.0)
  let cqt_out = FixedArray::make(n_bins, 0.0)

  let mut digest = 14695981039346656037UL

  // Mix CSR kernel sparsity fingerprint
  let mut total_nnz = 0
  for k = 0; k < n_bins; k = k + 1 {
    total_nnz = total_nnz + kernel[k].cols.length()
  }
  digest = mix64(digest, total_nnz.to_uint64())

  for f = 0; f < n_frames; f = f + 1 {
    synth_polyphonic_frame(spec_re, spec_im, n_fft, fs, f)
    fft_inplace(plan, spec_re, spec_im)
    compute_cqt_frame(kernel, spec_re, spec_im, cqt_out)

    let mut peak_bin = 0
    let mut peak_val = -1.0
    let mut centroid_num = 0.0
    let mut centroid_den = 0.0
    for k = 0; k < n_bins; k = k + 1 {
      let v = cqt_out[k]
      if v > peak_val {
        peak_val = v
        peak_bin = k
      }
      centroid_num = centroid_num + k.to_double() * v
      centroid_den = centroid_den + v
      let q = (v * 10000.0).to_int64()
      digest = mix64(digest, q.reinterpret_as_uint64())
    }
    let centroid_q = if centroid_den > 1.0e-9 {
      ((centroid_num / centroid_den) * 1000.0).to_int64()
    } else {
      0L
    }
    digest = mix64(digest, peak_bin.to_uint64())
    digest = mix64(digest, centroid_q.reinterpret_as_uint64())
  }

  digest
}
