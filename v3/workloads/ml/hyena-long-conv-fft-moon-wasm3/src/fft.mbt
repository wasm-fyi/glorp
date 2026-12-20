pub const CTX_LEN : Int = 512
pub const FFT_LEN : Int = 1024

pub struct FftPlan {
  n : Int
  log_n : Int
  bitrev : FixedArray[Int]
  tw_cos : FixedArray[Double]
  tw_sin : FixedArray[Double]
}

pub fn FftPlan::new(n : Int) -> FftPlan {
  let mut log_n = 0
  let mut t = 1
  while t < n {
    t = t << 1
    log_n = log_n + 1
  }
  let bitrev = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let mut rev = 0
    let mut x = i
    for _b = 0; _b < log_n; _b = _b + 1 {
      rev = (rev << 1) | (x & 1)
      x = x >> 1
    }
    bitrev[i] = rev
  }

  let half = n / 2
  let tw_cos = FixedArray::make(half, 1.0)
  let tw_sin = FixedArray::make(half, 0.0)
  let two_pi = 6.28318530717958647692
  for k = 0; k < half; k = k + 1 {
    let ang = -two_pi * k.to_double() / n.to_double()
    tw_cos[k] = @math.cos(ang)
    tw_sin[k] = @math.sin(ang)
  }

  { n, log_n, bitrev, tw_cos, tw_sin }
}

/// Iterative Cooley-Tukey Radix-2 complex FFT (invert = false) or IFFT (invert = true).
pub fn FftPlan::transform(
  self : FftPlan,
  re : FixedArray[Double],
  im : FixedArray[Double],
  invert : Bool,
) -> Unit {
  let n = self.n
  for i = 0; i < n; i = i + 1 {
    let j = self.bitrev[i]
    if i < j {
      let tr = re[i]
      let ti = im[i]
      re[i] = re[j]
      im[i] = im[j]
      re[j] = tr
      im[j] = ti
    }
  }

  let mut len = 2
  let mut stride = n / 2
  while len <= n {
    let half = len / 2
    for start = 0; start < n; start = start + len {
      for j = 0; j < half; j = j + 1 {
        let tw_idx = j * stride
        let wr = self.tw_cos[tw_idx]
        let wi = if invert { -self.tw_sin[tw_idx] } else { self.tw_sin[tw_idx] }
        let u_idx = start + j
        let v_idx = u_idx + half
        let vr = re[v_idx]
        let vi = im[v_idx]
        let tr = vr * wr - vi * wi
        let ti = vr * wi + vi * wr
        let ur = re[u_idx]
        let ui = im[u_idx]
        re[u_idx] = ur + tr
        im[u_idx] = ui + ti
        re[v_idx] = ur - tr
        im[v_idx] = ui - ti
      }
    }
    len = len << 1
    stride = stride >> 1
  }

  if invert {
    let inv_n = 1.0 / n.to_double()
    for i = 0; i < n; i = i + 1 {
      re[i] = re[i] * inv_n
      im[i] = im[i] * inv_n
    }
  }
}

/// Causal linear convolution of length-CTX_LEN signal with pre-transformed filter FFT,
/// plus diagonal skip term: y[t] = (h * u)[t] + skip * u[t].
pub fn causal_conv_fft(
  plan : FftPlan,
  signal : FixedArray[Double],
  sig_off : Int,
  filt_re : FixedArray[Double],
  filt_im : FixedArray[Double],
  filt_off : Int,
  skip_bias : Double,
  out : FixedArray[Double],
  out_off : Int,
  work_re : FixedArray[Double],
  work_im : FixedArray[Double],
) -> Unit {
  for i = 0; i < CTX_LEN; i = i + 1 {
    work_re[i] = signal[sig_off + i]
    work_im[i] = 0.0
  }
  for i = CTX_LEN; i < FFT_LEN; i = i + 1 {
    work_re[i] = 0.0
    work_im[i] = 0.0
  }

  plan.transform(work_re, work_im, false)

  for i = 0; i < FFT_LEN; i = i + 1 {
    let ar = work_re[i]
    let ai = work_im[i]
    let br = filt_re[filt_off + i]
    let bi = filt_im[filt_off + i]
    work_re[i] = ar * br - ai * bi
    work_im[i] = ar * bi + ai * br
  }

  plan.transform(work_re, work_im, true)

  for t = 0; t < CTX_LEN; t = t + 1 {
    out[out_off + t] = work_re[t] + skip_bias * signal[sig_off + t]
  }
}

/// Exact O(L^2) direct causal convolution for numerical verification.
pub fn causal_conv_direct(
  signal : FixedArray[Double],
  sig_off : Int,
  filt_time : FixedArray[Double],
  filt_off : Int,
  skip_bias : Double,
  out : FixedArray[Double],
) -> Unit {
  for t = 0; t < CTX_LEN; t = t + 1 {
    let mut acc = skip_bias * signal[sig_off + t]
    for tau = 0; tau <= t; tau = tau + 1 {
      acc = acc + filt_time[filt_off + tau] * signal[sig_off + (t - tau)]
    }
    out[t] = acc
  }
}
