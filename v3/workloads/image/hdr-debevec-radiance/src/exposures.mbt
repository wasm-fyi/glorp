// ============================================================================
// Synthetic HDR Scene, Nonlinear Camera Response & Bracketed Exposure Stack
// ============================================================================

priv struct HdrImage {
  width : Int
  height : Int
  r : Array[Double]
  g : Array[Double]
  b : Array[Double]
}

priv struct ExposureFrame {
  r : Array[Int]
  g : Array[Int]
  b : Array[Int]
  ln_dt : Double
}

priv struct ExposureStack {
  width : Int
  height : Int
  frames : Array[ExposureFrame]
}

fn clamp_i(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

/// Debevec-Malik triangle hat weighting function w(z) in [0, 128]
fn hat_weight(z : Int) -> Double {
  if z <= 127 {
    (z + 1).to_double()
  } else {
    (256 - z).to_double()
  }
}

/// Ground-truth nonlinear S-curve camera response mapping exposure X = E * dt -> [0, 255]
fn camera_response_u8(exposure : Double, channel : Int) -> Int {
  let gamma = if channel == 0 {
    0.88
  } else if channel == 1 {
    0.95
  } else {
    1.04
  }
  let x = if exposure < 0.0 { 0.0 } else { exposure }
  let xg = @math.pow(x, gamma)
  // Filmic shoulder + toe S-curve: f(X) = X^g / (X^g + 0.45)
  let s = xg / (xg + 0.45)
  let q = (s * 255.0 + 0.5).to_int()
  clamp_i(q, 0, 255)
}

fn generate_hdr_reference(width : Int, height : Int) -> HdrImage {
  let n = width * height
  let r = Array::make(n, 0.0)
  let g = Array::make(n, 0.0)
  let b = Array::make(n, 0.0)

  for y = 0; y < height; y = y + 1 {
    let fy = (y.to_double() + 0.5) / height.to_double() * 2.0 - 1.0
    for x = 0; x < width; x = x + 1 {
      let fx = (x.to_double() + 0.5) / width.to_double() * 2.0 - 1.0
      let idx = y * width + x

      // Dynamic range spanning ~0.015 (deep shadow) to ~180.0 (bright sun/window)
      let sun_d2 = (fx - 0.35) * (fx - 0.35) + (fy + 0.35) * (fy + 0.35)
      let sun = 160.0 * @math.exp(-sun_d2 * 18.0)

      let win_d2 = (fx + 0.45) * (fx + 0.45) + (fy - 0.10) * (fy - 0.10)
      let window = if fx > -0.75 && fx < -0.15 && fy > -0.45 && fy < 0.30 {
        28.0 * @math.exp(-win_d2 * 3.0)
      } else {
        0.0
      }

      let sky = 1.8 * @math.exp(-0.8 * (fy + 1.0)) +
        0.4 * (1.0 + @math.sin(fx * 4.5 + fy * 3.2))
      let shadow = if fy > 0.25 {
        0.02 + 0.08 * (0.5 + 0.5 * @math.cos(fx * 9.0) * @math.sin(fy * 7.0))
      } else {
        0.15
      }

      r[idx] = shadow + sky * 0.95 + window * 1.05 + sun * 1.12
      g[idx] = shadow + sky * 0.85 + window * 0.98 + sun * 0.96
      b[idx] = shadow + sky * 1.15 + window * 0.82 + sun * 0.72
    }
  }

  { width, height, r, g, b }
}

fn capture_exposure_stack(hdr : HdrImage) -> ExposureStack {
  let dts : Array[Double] = [0.0625, 0.125, 0.25, 0.5, 1.0, 2.0, 4.0, 8.0]
  let n = hdr.width * hdr.height
  let frames : Array[ExposureFrame] = Array(capacity=dts.length())

  for p = 0; p < dts.length(); p = p + 1 {
    let dt = dts[p]
    let ln_dt = @math.ln(dt)
    let fr = Array::make(n, 0)
    let fg = Array::make(n, 0)
    let fb = Array::make(n, 0)
    for i = 0; i < n; i = i + 1 {
      fr[i] = camera_response_u8(hdr.r[i] * dt, 0)
      fg[i] = camera_response_u8(hdr.g[i] * dt, 1)
      fb[i] = camera_response_u8(hdr.b[i] * dt, 2)
    }
    frames.push({ r: fr, g: fg, b: fb, ln_dt })
  }

  { width: hdr.width, height: hdr.height, frames }
}

fn select_stratified_samples(stack : ExposureStack, count : Int) -> Array[Int] {
  let n = stack.width * stack.height
  let samples : Array[Int] = Array(capacity=count)
  let step = if n / count > 1 { n / count } else { 1 }
  let mid_frame = stack.frames[stack.frames.length() / 2]

  let mut idx = 3
  while samples.length() < count && idx < n {
    let z = mid_frame.g[idx]
    if z > 4 && z < 251 {
      samples.push(idx)
    }
    idx = idx + step
  }
  // Fill any remaining slots deterministically if needed
  let mut fill = 0
  while samples.length() < count && fill < n {
    samples.push(fill)
    fill = fill + step
  }
  samples
}
