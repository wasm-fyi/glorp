///|
pub struct SparseKernelRow {
  bin : Int
  freq_hz : Double
  cols : FixedArray[Int]
  re : FixedArray[Double]
  im : FixedArray[Double]
  weight_fn : (Double) -> Double
}

///|
fn make_band_weight_fn(octave : Int) -> (Double) -> Double {
  let gain = match octave {
    0 => 0.85
    1 => 0.95
    2 => 1.00
    3 => 1.08
    4 => 1.15
    5 => 1.10
    _ => 0.92
  }
  fn(mag : Double) -> Double {
    @math.ln(1.0 + gain * mag * 24.0)
  }
}

///|
/// Build Brown-Puckette (1992) sparse Hermitian CSR spectral kernel rows
/// across `n_bins` semitone-spaced musical bins (7 octaves = 84 bins).
pub fn build_cqt_csr_kernel(
  plan : FftPlan,
  fs : Double,
  f_min : Double,
  n_bins : Int,
) -> FixedArray[SparseKernelRow] {
  let n_fft = plan.n
  let q_factor = 1.0 / (@math.pow(2.0, 1.0 / 12.0) - 1.0)
  let threshold = 0.0054
  let thresh2 = threshold * threshold
  let inv_nfft = 1.0 / n_fft.to_double()

  let re_buf = FixedArray::make(n_fft, 0.0)
  let im_buf = FixedArray::make(n_fft, 0.0)

  let rows = FixedArray::makei(n_bins, fn(k) {
    let f_k = f_min * @math.pow(2.0, k.to_double() / 12.0)
    let raw_nk = (fs * q_factor / f_k).ceil().to_int()
    let nk = if raw_nk > n_fft { n_fft } else if raw_nk < 16 { 16 } else { raw_nk }

    for i = 0; i < n_fft; i = i + 1 {
      re_buf[i] = 0.0
      im_buf[i] = 0.0
    }

    let start = (n_fft - nk) >> 1
    let inv_nk = 1.0 / nk.to_double()
    let two_pi = 2.0 * @math.PI
    let d_omega = (two_pi * f_k) / fs

    for j = 0; j < nk; j = j + 1 {
      let win = 0.54 - 0.46 * @math.cos((two_pi * j.to_double()) / (nk - 1).to_double())
      let ang = d_omega * j.to_double()
      // Store time-domain kernel atom scaled by 1/N_k
      re_buf[start + j] = (win * @math.cos(ang)) * inv_nk
      im_buf[start + j] = (win * @math.sin(ang)) * inv_nk
    }

    fft_inplace(plan, re_buf, im_buf)

    // Count non-zero sparse entries above Brown-Puckette threshold
    let mut nnz = 0
    for j = 0; j < n_fft; j = j + 1 {
      let kr = re_buf[j] * inv_nfft
      let ki = im_buf[j] * inv_nfft
      if kr * kr + ki * ki >= thresh2 {
        nnz = nnz + 1
      }
    }

    let cols = FixedArray::make(nnz, 0)
    let k_re = FixedArray::make(nnz, 0.0)
    let k_im = FixedArray::make(nnz, 0.0)
    let mut idx = 0
    for j = 0; j < n_fft; j = j + 1 {
      let kr = re_buf[j] * inv_nfft
      let ki = im_buf[j] * inv_nfft
      if kr * kr + ki * ki >= thresh2 {
        cols[idx] = j
        // Store Hermitian conjugate directly for fast dot-product
        k_re[idx] = kr
        k_im[idx] = -ki
        idx = idx + 1
      }
    }

    {
      bin: k,
      freq_hz: f_k,
      cols,
      re: k_re,
      im: k_im,
      weight_fn: make_band_weight_fn(k / 12),
    }
  })
  rows
}

///|
/// Multiply linear FFT spectrum by sparse CSR Hermitian kernel rows
/// and evaluate per-octave perceptual log weighting via typed function ref.
pub fn compute_cqt_frame(
  kernel : FixedArray[SparseKernelRow],
  spec_re : FixedArray[Double],
  spec_im : FixedArray[Double],
  out_cqt : FixedArray[Double],
) -> Unit {
  let n_bins = kernel.length()
  for k = 0; k < n_bins; k = k + 1 {
    let row = kernel[k]
    let nnz = row.cols.length()
    let mut acc_r = 0.0
    let mut acc_i = 0.0
    for m = 0; m < nnz; m = m + 1 {
      let c = row.cols[m]
      let xr = spec_re[c]
      let xi = spec_im[c]
      let kr = row.re[m]
      let ki = row.im[m]
      acc_r = acc_r + (xr * kr - xi * ki)
      acc_i = acc_i + (xr * ki + xi * kr)
    }
    let mag = (acc_r * acc_r + acc_i * acc_i).sqrt()
    out_cqt[k] = (row.weight_fn)(mag)
  }
}
