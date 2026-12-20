pub const MODEL_DIM : Int = 32
pub const HYENA_ORDER : Int = 3

pub struct HyenaLayer {
  // Linear projection weights [MODEL_DIM, (HYENA_ORDER + 1) * MODEL_DIM]
  in_proj : FixedArray[Double]
  // Depthwise short causal conv (k=3) weights [(HYENA_ORDER + 1) * MODEL_DIM * 3]
  short_conv_w : FixedArray[Double]
  // Output linear projection [MODEL_DIM, MODEL_DIM]
  out_proj : FixedArray[Double]
  // Implicit long-convolution modulated exponential filter banks (one per recurrence step)
  filters : Array[ModulatedFilterBank]
  // FFN SwiGLU weights: gate/up/down
  ffn_w1 : FixedArray[Double]
  ffn_w3 : FixedArray[Double]
  ffn_w2 : FixedArray[Double]
}

pub fn HyenaLayer::new(plan : FftPlan, seed_in : UInt64) -> HyenaLayer {
  let num_streams = HYENA_ORDER + 1
  let proj_dim = num_streams * MODEL_DIM
  let in_proj = FixedArray::make(MODEL_DIM * proj_dim, 0.0)
  let short_conv_w = FixedArray::make(proj_dim * 3, 0.0)
  let out_proj = FixedArray::make(MODEL_DIM * MODEL_DIM, 0.0)
  let ffn_hid = MODEL_DIM * 2
  let ffn_w1 = FixedArray::make(MODEL_DIM * ffn_hid, 0.0)
  let ffn_w3 = FixedArray::make(MODEL_DIM * ffn_hid, 0.0)
  let ffn_w2 = FixedArray::make(ffn_hid * MODEL_DIM, 0.0)

  let mut rng = seed_in
  let fill = fn(arr : FixedArray[Double], scale : Double) {
    for i = 0; i < arr.length(); i = i + 1 {
      let (nr, v) = rand_weight(rng, scale)
      rng = nr
      arr[i] = v
    }
  }

  let scale_d = 1.0 / MODEL_DIM.to_double().sqrt()
  fill(in_proj, scale_d)
  fill(short_conv_w, 0.45)
  fill(out_proj, scale_d)
  fill(ffn_w1, scale_d)
  fill(ffn_w3, scale_d)
  fill(ffn_w2, 1.0 / ffn_hid.to_double().sqrt())

  let filters : Array[ModulatedFilterBank] = []
  for o = 0; o < HYENA_ORDER; o = o + 1 {
    filters.push(
      build_modulated_filters(plan, MODEL_DIM, seed_in ^ (o.to_uint64() * 0x9E3779B97F4A7C15UL + 12345UL)),
    )
  }

  { in_proj, short_conv_w, out_proj, filters, ffn_w1, ffn_w3, ffn_w2 }
}

/// Token-wise RMSNorm on [CTX_LEN, MODEL_DIM] stored as channel-major [MODEL_DIM, CTX_LEN].
fn rmsnorm_channel_major(
  x : FixedArray[Double],
  out : FixedArray[Double],
  dim : Int,
  seq_len : Int,
) -> Unit {
  for t = 0; t < seq_len; t = t + 1 {
    let mut sq = 0.0
    for d = 0; d < dim; d = d + 1 {
      let v = x[d * seq_len + t]
      sq = sq + v * v
    }
    let inv = 1.0 / (sq / dim.to_double() + 1.0e-5).sqrt()
    for d = 0; d < dim; d = d + 1 {
      out[d * seq_len + t] = x[d * seq_len + t] * inv
    }
  }
}

/// Applies forward pass of one Hyena layer on channel-major `x [MODEL_DIM, CTX_LEN]`.
pub fn HyenaLayer::forward(
  self : HyenaLayer,
  plan : FftPlan,
  x : FixedArray[Double],
  normed : FixedArray[Double],
  streams : FixedArray[Double],
  z_buf : FixedArray[Double],
  conv_out : FixedArray[Double],
  work_re : FixedArray[Double],
  work_im : FixedArray[Double],
  ffn_a : FixedArray[Double],
  ffn_b : FixedArray[Double],
) -> Unit {
  let num_streams = HYENA_ORDER + 1
  let proj_dim = num_streams * MODEL_DIM

  // 1. Pre-norm
  rmsnorm_channel_major(x, normed, MODEL_DIM, CTX_LEN)

  // 2. Linear projection + causal short depthwise conv (kernel=3) producing (v, x_1, x_2, x_3)
  // streams layout: [stream][channel][time]
  for t = 0; t < CTX_LEN; t = t + 1 {
    for p = 0; p < proj_dim; p = p + 1 {
      let mut acc = 0.0
      for d = 0; d < MODEL_DIM; d = d + 1 {
        acc = acc + normed[d * CTX_LEN + t] * self.in_proj[d * proj_dim + p]
      }
      streams[p * CTX_LEN + t] = acc
    }
  }

  for p = 0; p < proj_dim; p = p + 1 {
    let base = p * CTX_LEN
    let w0 = self.short_conv_w[p * 3 + 0]
    let w1 = self.short_conv_w[p * 3 + 1]
    let w2 = self.short_conv_w[p * 3 + 2]
    // Backward loop in-place so t-1 and t-2 are untouched
    for t = CTX_LEN - 1; t >= 0; t = t - 1 {
      let s0 = streams[base + t]
      let s1 = if t >= 1 { streams[base + t - 1] } else { 0.0 }
      let s2 = if t >= 2 { streams[base + t - 2] } else { 0.0 }
      streams[base + t] = w0 * s0 + w1 * s1 + w2 * s2
    }
  }

  // 3. Initialize recurrence state z = v (stream 0)
  for i = 0; i < MODEL_DIM * CTX_LEN; i = i + 1 {
    z_buf[i] = streams[i]
  }

  // 4. Order-N Hyena recurrence: gate -> FFT long convolution
  for o = 0; o < HYENA_ORDER; o = o + 1 {
    let x_gate_off = (o + 1) * MODEL_DIM * CTX_LEN
    let fbank = self.filters[o]

    for d = 0; d < MODEL_DIM; d = d + 1 {
      let d_off = d * CTX_LEN
      for t = 0; t < CTX_LEN; t = t + 1 {
        z_buf[d_off + t] = z_buf[d_off + t] * streams[x_gate_off + d_off + t]
      }
      causal_conv_fft(
        plan,
        z_buf,
        d_off,
        fbank.freq_re,
        fbank.freq_im,
        d * FFT_LEN,
        fbank.skip_bias[d],
        conv_out,
        d_off,
        work_re,
        work_im,
      )
    }

    for i = 0; i < MODEL_DIM * CTX_LEN; i = i + 1 {
      z_buf[i] = conv_out[i]
    }
  }

  // 5. Output projection + residual connection
  for t = 0; t < CTX_LEN; t = t + 1 {
    for out_d = 0; out_d < MODEL_DIM; out_d = out_d + 1 {
      let mut acc = 0.0
      for in_d = 0; in_d < MODEL_DIM; in_d = in_d + 1 {
        acc = acc + z_buf[in_d * CTX_LEN + t] * self.out_proj[in_d * MODEL_DIM + out_d]
      }
      x[out_d * CTX_LEN + t] = x[out_d * CTX_LEN + t] + acc
    }
  }

  // 6. SwiGLU FFN sub-block with residual
  rmsnorm_channel_major(x, normed, MODEL_DIM, CTX_LEN)
  let ffn_hid = MODEL_DIM * 2
  for t = 0; t < CTX_LEN; t = t + 1 {
    for h = 0; h < ffn_hid; h = h + 1 {
      let mut g = 0.0
      let mut u = 0.0
      for d = 0; d < MODEL_DIM; d = d + 1 {
        let nv = normed[d * CTX_LEN + t]
        g = g + nv * self.ffn_w1[d * ffn_hid + h]
        u = u + nv * self.ffn_w3[d * ffn_hid + h]
      }
      let silu = g / (1.0 + @math.exp(-g))
      ffn_a[h] = silu * u
    }
    for d = 0; d < MODEL_DIM; d = d + 1 {
      let mut acc = 0.0
      for h = 0; h < ffn_hid; h = h + 1 {
        acc = acc + ffn_a[h] * self.ffn_w2[h * MODEL_DIM + d]
      }
      ffn_b[d] = acc
    }
    for d = 0; d < MODEL_DIM; d = d + 1 {
      x[d * CTX_LEN + t] = x[d * CTX_LEN + t] + ffn_b[d]
    }
  }
}
