fn clamp_int(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

/// Builds a 2D Summed Area Table (integral image) of dimensions (w + 1) x (h + 1)
/// with 1-based zero-padded top row and left column for branch-free box queries.
pub fn build_sat(src : FixedArray[Double], w : Int, h : Int) -> FixedArray[Double] {
  let sw = w + 1
  let sat = FixedArray::make(sw * (h + 1), 0.0)
  for y = 1; y <= h; y = y + 1 {
    let mut row_sum = 0.0
    let src_row = (y - 1) * w
    let sat_row = y * sw
    let prev_row = (y - 1) * sw
    for x = 1; x <= w; x = x + 1 {
      row_sum = row_sum + src[src_row + (x - 1)]
      sat[sat_row + x] = sat[prev_row + x] + row_sum
    }
  }
  sat
}

/// Computes O(1)/pixel box-filter mean of radius `r` using a precomputed SAT.
pub fn box_mean_sat(
  sat : FixedArray[Double],
  w : Int,
  h : Int,
  r : Int,
  dst : FixedArray[Double]
) -> Unit {
  let sw = w + 1
  for y = 0; y < h; y = y + 1 {
    let y0 = clamp_int(y - r, 0, h - 1)
    let y1 = clamp_int(y + r, 0, h - 1)
    let sy0 = y0 * sw
    let sy1 = (y1 + 1) * sw
    let dy = (y1 - y0 + 1).to_double()
    let dst_row = y * w
    for x = 0; x < w; x = x + 1 {
      let x0 = clamp_int(x - r, 0, w - 1)
      let x1 = clamp_int(x + r, 0, w - 1)
      let sum = sat[sy1 + (x1 + 1)] - sat[sy0 + (x1 + 1)] - sat[sy1 + x0] + sat[sy0 + x0]
      let area = dy * (x1 - x0 + 1).to_double()
      dst[dst_row + x] = sum / area
    }
  }
}

/// Area-averaged subsampling by integer factor `s`.
pub fn downsample_box(
  src : FixedArray[Double],
  w : Int,
  h : Int,
  s : Int
) -> (FixedArray[Double], Int, Int) {
  let dw = w / s
  let dh = h / s
  let dst = FixedArray::make(dw * dh, 0.0)
  let inv_area = 1.0 / (s * s).to_double()
  for dy = 0; dy < dh; dy = dy + 1 {
    for dx = 0; dx < dw; dx = dx + 1 {
      let mut acc = 0.0
      let sy0 = dy * s
      let sx0 = dx * s
      for ky = 0; ky < s; ky = ky + 1 {
        let row = (sy0 + ky) * w + sx0
        for kx = 0; kx < s; kx = kx + 1 {
          acc = acc + src[row + kx]
        }
      }
      dst[dy * dw + dx] = acc * inv_area
    }
  }
  (dst, dw, dh)
}

/// Bilinear upsampling from (sw, sh) back to full (dw, dh).
pub fn upsample_bilinear(
  src : FixedArray[Double],
  sw : Int,
  sh : Int,
  dw : Int,
  dh : Int,
  dst : FixedArray[Double]
) -> Unit {
  let scale_x = sw.to_double() / dw.to_double()
  let scale_y = sh.to_double() / dh.to_double()
  for y = 0; y < dh; y = y + 1 {
    let fy = (y.to_double() + 0.5) * scale_y - 0.5
    let y0 = clamp_int(fy.floor().to_int(), 0, sh - 1)
    let y1 = clamp_int(y0 + 1, 0, sh - 1)
    let ty = if fy < 0.0 { 0.0 } else { fy - y0.to_double() }
    let tyc = if ty > 1.0 { 1.0 } else { ty }
    let row0 = y0 * sw
    let row1 = y1 * sw
    let drow = y * dw
    for x = 0; x < dw; x = x + 1 {
      let fx = (x.to_double() + 0.5) * scale_x - 0.5
      let x0 = clamp_int(fx.floor().to_int(), 0, sw - 1)
      let x1 = clamp_int(x0 + 1, 0, sw - 1)
      let tx = if fx < 0.0 { 0.0 } else { fx - x0.to_double() }
      let txc = if tx > 1.0 { 1.0 } else { tx }
      let top = src[row0 + x0] * (1.0 - txc) + src[row0 + x1] * txc
      let bot = src[row1 + x0] * (1.0 - txc) + src[row1 + x1] * txc
      dst[drow + x] = top * (1.0 - tyc) + bot * tyc
    }
  }
}
