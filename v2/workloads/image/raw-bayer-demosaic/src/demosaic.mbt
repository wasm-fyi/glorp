pub struct RawMosaic {
  width : Int
  height : Int
  bit_depth : Int
  max_val : Int
  data : FixedArray[Int]
}

pub struct RgbImage {
  width : Int
  height : Int
  r : FixedArray[Int]
  g : FixedArray[Int]
  b : FixedArray[Int]
}

fn clamp_val(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

fn mirror_coord(i : Int, limit : Int) -> Int {
  let mut idx = i
  if idx < 0 {
    idx = -idx
  }
  if idx >= limit {
    idx = 2 * limit - 2 - idx
  }
  clamp_val(idx, 0, limit - 1)
}

fn sample_raw(raw : RawMosaic, x : Int, y : Int) -> Int {
  let mx = mirror_coord(x, raw.width)
  let my = mirror_coord(y, raw.height)
  raw.data[my * raw.width + mx]
}

// Malvar-He-Cutler 5x5 kernels scaled by 16 (exact integers, sum = 16).
// 1) G at R or G at B location:
//    [  0,  0, -2,  0,  0 ]
//    [  0,  0,  4,  0,  0 ]
//    [ -2,  4,  8,  4, -2 ] / 16
//    [  0,  0,  4,  0,  0 ]
//    [  0,  0, -2,  0,  0 ]
fn interp_g_at_rb(
  raw : RawMosaic,
  x : Int,
  y : Int,
) -> Int {
  let c = sample_raw(raw, x, y)
  let n1 = sample_raw(raw, x, y - 1)
  let s1 = sample_raw(raw, x, y + 1)
  let w1 = sample_raw(raw, x - 1, y)
  let e1 = sample_raw(raw, x + 1, y)
  let n2 = sample_raw(raw, x, y - 2)
  let s2 = sample_raw(raw, x, y + 2)
  let w2 = sample_raw(raw, x - 2, y)
  let e2 = sample_raw(raw, x + 2, y)
  let acc = (c << 3) + ((n1 + s1 + w1 + e1) << 2) - ((n2 + s2 + w2 + e2) << 1)
  clamp_val((acc + 8) >> 4, 0, raw.max_val)
}

// 2) R at Gr (or B at Gb): horizontal neighbors are same color, vertical are opposite:
//    [  0,  0,  1,  0,  0 ]
//    [  0, -2,  0, -2,  0 ]
//    [ -2,  8, 10,  8, -2 ] / 16
//    [  0, -2,  0, -2,  0 ]
//    [  0,  0,  1,  0,  0 ]
fn interp_horiz_chroma(
  raw : RawMosaic,
  x : Int,
  y : Int,
) -> Int {
  let c = sample_raw(raw, x, y)
  let w1 = sample_raw(raw, x - 1, y)
  let e1 = sample_raw(raw, x + 1, y)
  let nw = sample_raw(raw, x - 1, y - 1)
  let ne = sample_raw(raw, x + 1, y - 1)
  let sw = sample_raw(raw, x - 1, y + 1)
  let se = sample_raw(raw, x + 1, y + 1)
  let w2 = sample_raw(raw, x - 2, y)
  let e2 = sample_raw(raw, x + 2, y)
  let n2 = sample_raw(raw, x, y - 2)
  let s2 = sample_raw(raw, x, y + 2)
  let acc = c * 10 + ((w1 + e1) << 3) - ((nw + ne + sw + se + w2 + e2) << 1) + (n2 + s2)
  clamp_val((acc + 8) >> 4, 0, raw.max_val)
}

// 3) R at Gb (or B at Gr): vertical neighbors are same color, horizontal are opposite:
//    [  0,  0, -2,  0,  0 ]
//    [  0, -2,  8, -2,  0 ]
//    [  1,  0, 10,  0,  1 ] / 16
//    [  0, -2,  8, -2,  0 ]
//    [  0,  0, -2,  0,  0 ]
fn interp_vert_chroma(
  raw : RawMosaic,
  x : Int,
  y : Int,
) -> Int {
  let c = sample_raw(raw, x, y)
  let n1 = sample_raw(raw, x, y - 1)
  let s1 = sample_raw(raw, x, y + 1)
  let nw = sample_raw(raw, x - 1, y - 1)
  let ne = sample_raw(raw, x + 1, y - 1)
  let sw = sample_raw(raw, x - 1, y + 1)
  let se = sample_raw(raw, x + 1, y + 1)
  let n2 = sample_raw(raw, x, y - 2)
  let s2 = sample_raw(raw, x, y + 2)
  let w2 = sample_raw(raw, x - 2, y)
  let e2 = sample_raw(raw, x + 2, y)
  let acc = c * 10 + ((n1 + s1) << 3) - ((nw + ne + sw + se + n2 + s2) << 1) + (w2 + e2)
  clamp_val((acc + 8) >> 4, 0, raw.max_val)
}

// 4) R at B (or B at R): diagonal neighbors are target color:
//    [  0,  0, -3,  0,  0 ]
//    [  0,  4,  0,  4,  0 ]
//    [ -3,  0, 12,  0, -3 ] / 16
//    [  0,  4,  0,  4,  0 ]
//    [  0,  0, -3,  0,  0 ]
fn interp_diag_chroma(
  raw : RawMosaic,
  x : Int,
  y : Int,
) -> Int {
  let c = sample_raw(raw, x, y)
  let nw = sample_raw(raw, x - 1, y - 1)
  let ne = sample_raw(raw, x + 1, y - 1)
  let sw = sample_raw(raw, x - 1, y + 1)
  let se = sample_raw(raw, x + 1, y + 1)
  let n2 = sample_raw(raw, x, y - 2)
  let s2 = sample_raw(raw, x, y + 2)
  let w2 = sample_raw(raw, x - 2, y)
  let e2 = sample_raw(raw, x + 2, y)
  let acc = c * 12 + ((nw + ne + sw + se) << 2) - (n2 + s2 + w2 + e2) * 3
  clamp_val((acc + 8) >> 4, 0, raw.max_val)
}

// Fast interior 5x5 convolution step without boundary checks (2 <= x < width-2, 2 <= y < height-2)
fn convolve_5x5_interior(
  data : FixedArray[Int],
  stride : Int,
  x : Int,
  y : Int,
  kernel : FixedArray[Int],
  max_val : Int,
) -> Int {
  let mut acc = 0
  let mut k = 0
  for dy = -2; dy <= 2; dy = dy + 1 {
    let row = (y + dy) * stride + x
    acc = acc +
      data[row - 2] * kernel[k] +
      data[row - 1] * kernel[k + 1] +
      data[row] * kernel[k + 2] +
      data[row + 1] * kernel[k + 3] +
      data[row + 2] * kernel[k + 4]
    k = k + 5
  }
  clamp_val((acc + 8) >> 4, 0, max_val)
}

pub fn malvar_he_cutler_demosaic(raw : RawMosaic) -> RgbImage {
  let w = raw.width
  let h = raw.height
  let n = w * h
  let r_out = FixedArray::make(n, 0)
  let g_out = FixedArray::make(n, 0)
  let b_out = FixedArray::make(n, 0)

  let k_g_at_rb : FixedArray[Int] = [
    0, 0, -2, 0, 0,
    0, 0, 4, 0, 0,
    -2, 4, 8, 4, -2,
    0, 0, 4, 0, 0,
    0, 0, -2, 0, 0,
  ]
  let k_horiz : FixedArray[Int] = [
    0, 0, 1, 0, 0,
    0, -2, 0, -2, 0,
    -2, 8, 10, 8, -2,
    0, -2, 0, -2, 0,
    0, 0, 1, 0, 0,
  ]
  let k_vert : FixedArray[Int] = [
    0, 0, -2, 0, 0,
    0, -2, 8, -2, 0,
    1, 0, 10, 0, 1,
    0, -2, 8, -2, 0,
    0, 0, -2, 0, 0,
  ]
  let k_diag : FixedArray[Int] = [
    0, 0, -3, 0, 0,
    0, 4, 0, 4, 0,
    -3, 0, 12, 0, -3,
    0, 4, 0, 4, 0,
    0, 0, -3, 0, 0,
  ]

  let data = raw.data
  let max_val = raw.max_val

  for y = 0; y < h; y = y + 1 {
    let interior_y = y >= 2 && y < h - 2
    let row_off = y * w
    let even_y = (y & 1) == 0
    for x = 0; x < w; x = x + 1 {
      let idx = row_off + x
      let center = data[idx]
      let even_x = (x & 1) == 0
      let interior = interior_y && x >= 2 && x < w - 2

      if even_y && even_x {
        // R site
        r_out[idx] = center
        if interior {
          g_out[idx] = convolve_5x5_interior(data, w, x, y, k_g_at_rb, max_val)
          b_out[idx] = convolve_5x5_interior(data, w, x, y, k_diag, max_val)
        } else {
          g_out[idx] = interp_g_at_rb(raw, x, y)
          b_out[idx] = interp_diag_chroma(raw, x, y)
        }
      } else if even_y && !even_x {
        // Gr site
        g_out[idx] = center
        if interior {
          r_out[idx] = convolve_5x5_interior(data, w, x, y, k_horiz, max_val)
          b_out[idx] = convolve_5x5_interior(data, w, x, y, k_vert, max_val)
        } else {
          r_out[idx] = interp_horiz_chroma(raw, x, y)
          b_out[idx] = interp_vert_chroma(raw, x, y)
        }
      } else if !even_y && even_x {
        // Gb site
        g_out[idx] = center
        if interior {
          r_out[idx] = convolve_5x5_interior(data, w, x, y, k_vert, max_val)
          b_out[idx] = convolve_5x5_interior(data, w, x, y, k_horiz, max_val)
        } else {
          r_out[idx] = interp_vert_chroma(raw, x, y)
          b_out[idx] = interp_horiz_chroma(raw, x, y)
        }
      } else {
        // B site
        b_out[idx] = center
        if interior {
          g_out[idx] = convolve_5x5_interior(data, w, x, y, k_g_at_rb, max_val)
          r_out[idx] = convolve_5x5_interior(data, w, x, y, k_diag, max_val)
        } else {
          g_out[idx] = interp_g_at_rb(raw, x, y)
          r_out[idx] = interp_diag_chroma(raw, x, y)
        }
      }
    }
  }

  { width: w, height: h, r: r_out, g: g_out, b: b_out }
}
