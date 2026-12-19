pub const FILTER_EMB_DIM : Int = 16
pub const FILTER_HID_DIM : Int = 32

pub struct ModulatedFilterBank {
  channels : Int
  // Frequency-domain precomputed filter spectra: [channels * FFT_LEN]
  freq_re : FixedArray[Double]
  freq_im : FixedArray[Double]
  // Retain channel 0 time-domain kernel for direct O(L^2) exactness verification
  ch0_time : FixedArray[Double]
  skip_bias : FixedArray[Double]
}

fn splitmix64_f(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn rand_weight(rng_in : UInt64, scale : Double) -> (UInt64, Double) {
  let rng = splitmix64_f(rng_in)
  let u = ((rng & 0xFFFFFFUL).to_double() / 16777216.0) * 2.0 - 1.0
  (rng, u * scale)
}

/// Builds an implicit Hyena filter bank:
/// 1. Sinusoidal positional encoding of t / L
/// 2. 2-layer periodic SIREN MLP (sin activations) generating long filter kernels
/// 3. Exponential decay window modulation exp(-alpha_d * (t / L))
/// 4. Zero-padded FFT into frequency domain
pub fn build_modulated_filters(
  plan : FftPlan,
  channels : Int,
  seed : UInt64,
) -> ModulatedFilterBank {
  let freq_re = FixedArray::make(channels * FFT_LEN, 0.0)
  let freq_im = FixedArray::make(channels * FFT_LEN, 0.0)
  let ch0_time = FixedArray::make(CTX_LEN, 0.0)
  let skip_bias = FixedArray::make(channels, 0.0)

  let w1 = FixedArray::make(FILTER_EMB_DIM * FILTER_HID_DIM, 0.0)
  let b1 = FixedArray::make(FILTER_HID_DIM, 0.0)
  let w2 = FixedArray::make(FILTER_HID_DIM * channels, 0.0)
  let b2 = FixedArray::make(channels, 0.0)
  let decay_alpha = FixedArray::make(channels, 0.0)

  let mut rng = seed
  for i = 0; i < w1.length(); i = i + 1 {
    let (nr, v) = rand_weight(rng, 0.45)
    rng = nr
    w1[i] = v
  }
  for i = 0; i < b1.length(); i = i + 1 {
    let (nr, v) = rand_weight(rng, 1.2)
    rng = nr
    b1[i] = v
  }
  for i = 0; i < w2.length(); i = i + 1 {
    let (nr, v) = rand_weight(rng, 0.18)
    rng = nr
    w2[i] = v
  }
  for i = 0; i < b2.length(); i = i + 1 {
    let (nr, v) = rand_weight(rng, 0.1)
    rng = nr
    b2[i] = v
  }
  for d = 0; d < channels; d = d + 1 {
    let (nr, v) = rand_weight(rng, 0.25)
    rng = nr
    skip_bias[d] = 0.5 + v
    // Exponential decay rates spanning fast (local) to slow (long-context) filters
    decay_alpha[d] = 0.8 + 4.5 * (d.to_double() / channels.to_double())
  }

  let pos_emb = FixedArray::make(FILTER_EMB_DIM, 0.0)
  let hid = FixedArray::make(FILTER_HID_DIM, 0.0)
  let time_buf = FixedArray::make(channels * CTX_LEN, 0.0)

  let two_pi = 6.28318530717958647692
  for t = 0; t < CTX_LEN; t = t + 1 {
    let t_norm = t.to_double() / CTX_LEN.to_double()
    pos_emb[0] = t_norm
    pos_emb[1] = 1.0 - t_norm
    for k = 1; k < FILTER_EMB_DIM / 2; k = k + 1 {
      let freq = (1 << (k - 1)).to_double() * two_pi * t_norm
      pos_emb[2 * k] = @math.sin(freq)
      pos_emb[2 * k + 1] = @math.cos(freq)
    }

    // SIREN hidden layer: sin(w0 * (W1 * pos + b1))
    for h = 0; h < FILTER_HID_DIM; h = h + 1 {
      let mut acc = b1[h]
      for e = 0; e < FILTER_EMB_DIM; e = e + 1 {
        acc = acc + pos_emb[e] * w1[e * FILTER_HID_DIM + h]
      }
      hid[h] = @math.sin(3.0 * acc)
    }

    // Output channels + exponential decay window modulation
    for d = 0; d < channels; d = d + 1 {
      let mut acc = b2[d]
      for h = 0; h < FILTER_HID_DIM; h = h + 1 {
        acc = acc + hid[h] * w2[h * channels + d]
      }
      let win = @math.exp(-decay_alpha[d] * t_norm)
      let val = (acc * win) / 32.0
      time_buf[d * CTX_LEN + t] = val
    }
  }

  for t = 0; t < CTX_LEN; t = t + 1 {
    ch0_time[t] = time_buf[t]
  }

  // Transform each channel's modulated exponential filter into frequency domain
  let work_re = FixedArray::make(FFT_LEN, 0.0)
  let work_im = FixedArray::make(FFT_LEN, 0.0)
  for d = 0; d < channels; d = d + 1 {
    let t_off = d * CTX_LEN
    for t = 0; t < CTX_LEN; t = t + 1 {
      work_re[t] = time_buf[t_off + t]
      work_im[t] = 0.0
    }
    for t = CTX_LEN; t < FFT_LEN; t = t + 1 {
      work_re[t] = 0.0
      work_im[t] = 0.0
    }
    plan.transform(work_re, work_im, false)
    let f_off = d * FFT_LEN
    for i = 0; i < FFT_LEN; i = i + 1 {
      freq_re[f_off + i] = work_re[i]
      freq_im[f_off + i] = work_im[i]
    }
  }

  { channels, freq_re, freq_im, ch0_time, skip_bias }
}
