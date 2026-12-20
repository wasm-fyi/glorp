///|
/// Converts RGB (0..255) to OpenCV-style HSV: H in [0..179], S in [0..255], V in [0..255].
pub fn rgb_to_hsv(r : Int, g : Int, b : Int) -> (Int, Int, Int) {
  let max_c = if r >= g && r >= b {
    r
  } else if g >= b {
    g
  } else {
    b
  }
  let min_c = if r <= g && r <= b {
    r
  } else if g <= b {
    g
  } else {
    b
  }
  let delta = max_c - min_c
  let v = max_c
  let s = if max_c > 0 { (delta * 255) / max_c } else { 0 }
  let mut h = 0
  if delta > 0 {
    if max_c == r {
      h = (30 * (g - b)) / delta
    } else if max_c == g {
      h = 60 + (30 * (b - r)) / delta
    } else {
      h = 120 + (30 * (r - g)) / delta
    }
    if h < 0 {
      h = h + 180
    }
  }
  (h, s, v)
}

///|
/// Builds a normalized 16-bin Hue histogram inside `roi` using Epanechnikov spatial weighting.
pub fn build_hue_model(frame : FrameRGB, roi : BBox, n_bins : Int) -> HueModel {
  let bins = FixedArray::make(n_bins, 0.0)
  let cx = roi.x.to_double() + roi.w.to_double() * 0.5
  let cy = roi.y.to_double() + roi.h.to_double() * 0.5
  let rx = if roi.w > 1 { roi.w.to_double() * 0.5 } else { 1.0 }
  let ry = if roi.h > 1 { roi.h.to_double() * 0.5 } else { 1.0 }

  let x0 = clamp_int(roi.x, 0, frame.w - 1)
  let y0 = clamp_int(roi.y, 0, frame.h - 1)
  let x1 = clamp_int(roi.x + roi.w, 0, frame.w)
  let y1 = clamp_int(roi.y + roi.h, 0, frame.h)

  let mut max_bin = 1.0e-9
  for y = y0; y < y1; y = y + 1 {
    let dy = (y.to_double() + 0.5 - cy) / ry
    for x = x0; x < x1; x = x + 1 {
      let dx = (x.to_double() + 0.5 - cx) / rx
      let r2 = dx * dx + dy * dy
      if r2 < 1.0 {
        let base = (y * frame.w + x) * 3
        let (h, s, v) = rgb_to_hsv(
          frame.data[base],
          frame.data[base + 1],
          frame.data[base + 2],
        )
        if s >= 45 && v >= 40 {
          let bin = clamp_int((h * n_bins) / 180, 0, n_bins - 1)
          let w = 1.0 - r2
          bins[bin] = bins[bin] + w
          if bins[bin] > max_bin {
            max_bin = bins[bin]
          }
        }
      }
    }
  }

  // Normalize histogram peak to 255.0 for OpenCV-compatible backprojection weights
  let scale = 255.0 / max_bin
  for b = 0; b < n_bins; b = b + 1 {
    bins[b] = bins[b] * scale
  }
  { bins, n_bins }
}

///|
/// Computes per-pixel Hue backprojection likelihood map in [0.0 .. 255.0].
pub fn backproject(
  frame : FrameRGB,
  model : HueModel,
  prob : FixedArray[Double],
) -> Unit {
  let total = frame.w * frame.h
  for idx = 0; idx < total; idx = idx + 1 {
    let base = idx * 3
    let (h, s, v) = rgb_to_hsv(
      frame.data[base],
      frame.data[base + 1],
      frame.data[base + 2],
    )
    if s >= 45 && v >= 40 {
      let bin = clamp_int((h * model.n_bins) / 180, 0, model.n_bins - 1)
      prob[idx] = model.bins[bin]
    } else {
      prob[idx] = 0.0
    }
  }
}
