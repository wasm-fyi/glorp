fn fnv1a_u64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

fn quant_i64(x : Double) -> UInt64 {
  let scaled = x * 1000000.0
  let rounded = if scaled >= 0.0 { scaled + 0.5 } else { scaled - 0.5 }
  rounded.to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let plan = FftPlan::new(FFT_LEN)
  let layer0 = HyenaLayer::new(plan, 0x4859454E41303031UL)
  let layer1 = HyenaLayer::new(plan, 0x4859454E41303032UL)

  let x = FixedArray::make(MODEL_DIM * CTX_LEN, 0.0)
  let normed = FixedArray::make(MODEL_DIM * CTX_LEN, 0.0)
  let streams = FixedArray::make((HYENA_ORDER + 1) * MODEL_DIM * CTX_LEN, 0.0)
  let z_buf = FixedArray::make(MODEL_DIM * CTX_LEN, 0.0)
  let conv_out = FixedArray::make(MODEL_DIM * CTX_LEN, 0.0)
  let work_re = FixedArray::make(FFT_LEN, 0.0)
  let work_im = FixedArray::make(FFT_LEN, 0.0)
  let ffn_a = FixedArray::make(MODEL_DIM * 2, 0.0)
  let ffn_b = FixedArray::make(MODEL_DIM, 0.0)

  // Synthesize 512-token multi-channel sequence with periodic + impulse + slow drift
  let mut rng = 0x5120512046465439UL
  for d = 0; d < MODEL_DIM; d = d + 1 {
    let freq = 0.02 * (d + 1).to_double()
    for t = 0; t < CTX_LEN; t = t + 1 {
      rng = splitmix64_f(rng)
      let noise = ((rng & 0xFFFFUL).to_double() / 65536.0) * 0.2 - 0.1
      let wave = @math.sin(freq * t.to_double()) * 0.65 + noise
      let pulse = if t == (d * 13) % CTX_LEN { 0.8 } else { 0.0 }
      x[d * CTX_LEN + t] = wave + pulse
    }
  }

  // Verify FFT causal convolution matches O(L^2) time-domain convolution on channel 0
  let fft_chk = FixedArray::make(CTX_LEN, 0.0)
  let dir_chk = FixedArray::make(CTX_LEN, 0.0)
  let fb0 = layer0.filters[0]
  causal_conv_fft(
    plan,
    x,
    0,
    fb0.freq_re,
    fb0.freq_im,
    0,
    fb0.skip_bias[0],
    fft_chk,
    0,
    work_re,
    work_im,
  )
  causal_conv_direct(x, 0, fb0.ch0_time, 0, fb0.skip_bias[0], dir_chk)
  for t = 0; t < CTX_LEN; t = t + 1 {
    if (fft_chk[t] - dir_chk[t]).abs() > 1.0e-10 {
      return 0xDEAD0001UL | t.to_uint64()
    }
  }

  // Run 2-layer Order-3 Hyena network over 512-token context
  layer0.forward(plan, x, normed, streams, z_buf, conv_out, work_re, work_im, ffn_a, ffn_b)
  layer1.forward(plan, x, normed, streams, z_buf, conv_out, work_re, work_im, ffn_a, ffn_b)

  let mut hash = 14695981039346656037UL
  for i = 0; i < x.length(); i = i + 4 {
    hash = fnv1a_u64(hash, quant_i64(x[i]))
  }
  hash
}
