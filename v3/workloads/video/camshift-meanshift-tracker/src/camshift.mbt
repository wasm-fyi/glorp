///|
/// Mean-shift centroid convergence followed by 2nd-order central moment ellipse fitting (CAMShift).
pub fn camshift_step(
  prob : FixedArray[Double],
  w : Int,
  h : Int,
  state : TrackState,
  max_iter : Int,
  fit_scale : (Double, Double) -> Double,
) -> Unit {
  let box = state.bbox
  if box.w <= 0 {
    box.w = 8
  }
  if box.h <= 0 {
    box.h = 8
  }

  let mut m00 = 0.0
  let mut m10 = 0.0
  let mut m01 = 0.0
  let mut m20 = 0.0
  let mut m02 = 0.0
  let mut m11 = 0.0

  for _iter = 0; _iter < max_iter; _iter = _iter + 1 {
    let x0 = clamp_int(box.x, 0, w - 1)
    let y0 = clamp_int(box.y, 0, h - 1)
    let x1 = clamp_int(box.x + box.w, 1, w)
    let y1 = clamp_int(box.y + box.h, 1, h)

    m00 = 0.0
    m10 = 0.0
    m01 = 0.0
    for y = y0; y < y1; y = y + 1 {
      let yf = y.to_double()
      let row_off = y * w
      for x = x0; x < x1; x = x + 1 {
        let p = prob[row_off + x]
        if p > 0.0 {
          let xf = x.to_double()
          m00 = m00 + p
          m10 = m10 + xf * p
          m01 = m01 + yf * p
        }
      }
    }

    if m00 < 1.0 {
      break
    }

    let inv_m00 = 1.0 / m00
    let nx = m10 * inv_m00
    let ny = m01 * inv_m00
    let dx = (nx - (box.x.to_double() + box.w.to_double() * 0.5)).to_int()
    let dy = (ny - (box.y.to_double() + box.h.to_double() * 0.5)).to_int()

    box.x = clamp_int(box.x + dx, 0, w - box.w)
    box.y = clamp_int(box.y + dy, 0, h - box.h)

    if dx == 0 && dy == 0 {
      break
    }
  }

  // Expand slightly for 2nd-order spatial moment fitting
  let rx0 = clamp_int(box.x - 2, 0, w - 1)
  let ry0 = clamp_int(box.y - 2, 0, h - 1)
  let rx1 = clamp_int(box.x + box.w + 2, 1, w)
  let ry1 = clamp_int(box.y + box.h + 2, 1, h)

  m00 = 0.0
  m10 = 0.0
  m01 = 0.0
  m20 = 0.0
  m02 = 0.0
  m11 = 0.0

  for y = ry0; y < ry1; y = y + 1 {
    let yf = y.to_double()
    let yf2 = yf * yf
    let row_off = y * w
    for x = rx0; x < rx1; x = x + 1 {
      let p = prob[row_off + x]
      if p > 0.0 {
        let xf = x.to_double()
        m00 = m00 + p
        m10 = m10 + xf * p
        m01 = m01 + yf * p
        m20 = m20 + xf * xf * p
        m02 = m02 + yf2 * p
        m11 = m11 + xf * yf * p
      }
    }
  }

  if m00 >= 1.0 {
    let inv_m00 = 1.0 / m00
    let xc = m10 * inv_m00
    let yc = m01 * inv_m00
    let a = m20 * inv_m00 - xc * xc
    let c = m02 * inv_m00 - yc * yc
    let b = 2.0 * (m11 * inv_m00 - xc * yc)

    let diff = a - c
    let disc = (diff * diff + b * b).sqrt()
    let l1 = 0.5 * (a + c + disc)
    let l2_raw = 0.5 * (a + c - disc)
    let l2 = if l2_raw > 0.25 { l2_raw } else { 0.25 }

    let major = 2.0 * (2.0 * l1).sqrt()
    let minor = 2.0 * (2.0 * l2).sqrt()
    let angle = 0.5 * @math.atan2(b, diff)

    state.cx = xc
    state.cy = yc
    state.major = major
    state.minor = minor
    state.angle = angle
    state.m00 = m00

    // Adaptive search window size via CAMShift scale rule + typed function ref callback
    let s = fit_scale(m00, major)
    let cs = @math.cos(angle).abs()
    let sn = @math.sin(angle).abs()
    let new_w = clamp_int((major * cs + minor * sn + s * 0.25).to_int(), 10, w - 4)
    let new_h = clamp_int((major * sn + minor * cs + s * 0.25).to_int(), 10, h - 4)
    box.w = new_w
    box.h = new_h
    box.x = clamp_int((xc - new_w.to_double() * 0.5).to_int(), 0, w - new_w)
    box.y = clamp_int((yc - new_h.to_double() * 0.5).to_int(), 0, h - new_h)
  }
}
