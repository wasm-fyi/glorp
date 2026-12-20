fn poly_blep(t : Double, dt : Double) -> Double {
  if t < dt {
    let x = t / dt
    x + x - x * x - 1.0
  } else if t > 1.0 - dt {
    let x = (t - 1.0) / dt
    x * x + x + x + 1.0
  } else {
    0.0
  }
}

pub fn kernel_osc_sine(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let out = arena[node.buf_id]
  let freq = node.params[0]
  let amp = node.params[1]
  let inc = freq / SAMPLE_RATE
  let two_pi = 2.0 * @math.PI
  let mut ph = node.state.phase
  for i = 0; i < block_size; i = i + 1 {
    out[i] = amp * @math.sin(two_pi * ph)
    ph = ph + inc
    if ph >= 1.0 {
      ph = ph - 1.0
    }
  }
  node.state.phase = ph
}

pub fn kernel_osc_saw(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let out = arena[node.buf_id]
  let freq = node.params[0]
  let amp = node.params[1]
  let dt = freq / SAMPLE_RATE
  let mut ph = node.state.phase
  for i = 0; i < block_size; i = i + 1 {
    let mut s = 2.0 * ph - 1.0
    s = s - poly_blep(ph, dt)
    out[i] = amp * s
    ph = ph + dt
    if ph >= 1.0 {
      ph = ph - 1.0
    }
  }
  node.state.phase = ph
}

pub fn kernel_biquad_lp(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let inp = arena[node.input_bufs[0]]
  let out = arena[node.buf_id]
  let cutoff = node.params[0]
  let q = node.params[1]
  let w0 = 2.0 * @math.PI * (cutoff / SAMPLE_RATE)
  let cosw = @math.cos(w0)
  let alpha = @math.sin(w0) / (2.0 * q)
  let a0 = 1.0 + alpha
  let b0 = ((1.0 - cosw) * 0.5) / a0
  let b1 = (1.0 - cosw) / a0
  let b2 = b0
  let a1 = (-2.0 * cosw) / a0
  let a2 = (1.0 - alpha) / a0

  let mut z1 = node.state.z1
  let mut z2 = node.state.z2
  for i = 0; i < block_size; i = i + 1 {
    let x = inp[i]
    let y = b0 * x + z1
    z1 = b1 * x - a1 * y + z2
    z2 = b2 * x - a2 * y
    out[i] = y
  }
  node.state.z1 = z1
  node.state.z2 = z2
}

pub fn kernel_biquad_bp(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let inp = arena[node.input_bufs[0]]
  let out = arena[node.buf_id]
  let center = node.params[0]
  let q = node.params[1]
  let w0 = 2.0 * @math.PI * (center / SAMPLE_RATE)
  let cosw = @math.cos(w0)
  let alpha = @math.sin(w0) / (2.0 * q)
  let a0 = 1.0 + alpha
  let b0 = alpha / a0
  let b1 = 0.0
  let b2 = -alpha / a0
  let a1 = (-2.0 * cosw) / a0
  let a2 = (1.0 - alpha) / a0

  let mut z1 = node.state.z1
  let mut z2 = node.state.z2
  for i = 0; i < block_size; i = i + 1 {
    let x = inp[i]
    let y = b0 * x + z1
    z1 = b1 * x - a1 * y + z2
    z2 = b2 * x - a2 * y
    out[i] = y
  }
  node.state.z1 = z1
  node.state.z2 = z2
}

pub fn kernel_waveshaper(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let inp = arena[node.input_bufs[0]]
  let out = arena[node.buf_id]
  let drive = node.params[0]
  for i = 0; i < block_size; i = i + 1 {
    let x = inp[i] * drive
    // Padé approximant of tanh(x) clamped to [-3, 3]
    let xc = if x > 3.0 { 3.0 } else if x < -3.0 { -3.0 } else { x }
    let x2 = xc * xc
    out[i] = (xc * (27.0 + x2)) / (27.0 + 9.0 * x2)
  }
}

pub fn kernel_comb_delay(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let inp = arena[node.input_bufs[0]]
  let out = arena[node.buf_id]
  let fb = node.params[0]
  let wet = node.params[1]
  let dbuf = node.state.delay_buf
  let dlen = dbuf.length()
  let mut wp = node.state.write_pos
  for i = 0; i < block_size; i = i + 1 {
    let delayed = dbuf[wp]
    let x = inp[i]
    let next_d = x + fb * delayed
    dbuf[wp] = if next_d > 2.0 { 2.0 } else if next_d < -2.0 { -2.0 } else { next_d }
    out[i] = x * (1.0 - wet) + delayed * wet
    wp = wp + 1
    if wp >= dlen {
      wp = 0
    }
  }
  node.state.write_pos = wp
}

pub fn kernel_gain_env(
  node : DspNode,
  arena : Array[Array[Double]],
  block_idx : Int,
  block_size : Int
) -> Unit {
  let inp = arena[node.input_bufs[0]]
  let out = arena[node.buf_id]
  let base_gain = node.params[0]
  let lfo_hz = node.params[1]
  let two_pi = 2.0 * @math.PI
  let t0 = (block_idx * block_size).to_double() / SAMPLE_RATE
  let dt = 1.0 / SAMPLE_RATE
  for i = 0; i < block_size; i = i + 1 {
    let t = t0 + i.to_double() * dt
    let mod_g = 0.65 + 0.35 * @math.sin(two_pi * lfo_hz * t)
    out[i] = inp[i] * base_gain * mod_g
  }
}

pub fn kernel_mixer(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let out = arena[node.buf_id]
  for i = 0; i < block_size; i = i + 1 {
    out[i] = 0.0
  }
  for k = 0; k < node.inputs.length(); k = k + 1 {
    let inp = arena[node.input_bufs[k]]
    let w = if k < node.params.length() { node.params[k] } else { 1.0 }
    for i = 0; i < block_size; i = i + 1 {
      out[i] = out[i] + inp[i] * w
    }
  }
}

pub fn kernel_sink(
  node : DspNode,
  arena : Array[Array[Double]],
  _block_idx : Int,
  block_size : Int
) -> Unit {
  let inp = arena[node.input_bufs[0]]
  let out = arena[node.buf_id]
  for i = 0; i < block_size; i = i + 1 {
    let v = inp[i]
    out[i] = if v > 1.5 { 1.5 } else if v < -1.5 { -1.5 } else { v }
  }
}
