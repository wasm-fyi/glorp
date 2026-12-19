///|
/// VP8L Spatial Predictor (modes 0..13), Cross-Color, Subtract-Green, and Color-Indexing transforms.
/// Integrates Wasm 3.0 typed-function-references + branch-hinting via vp8l_pred_channel_ref.

extern "wasm" fn vp8l_pred_channel_ref(kind : Int, l : Int, t : Int, tl : Int) -> Int = "vp8l_hints" "vp8l_pred_channel_ref"

///|
fn avg2_channel(a : Int, b : Int) -> Int {
  (a + b) >> 1
}

///|
fn avg2_argb(a : UInt, b : UInt) -> UInt {
  let aa = avg2_channel((a >> 24).reinterpret_as_int() & 255, (b >> 24).reinterpret_as_int() & 255)
  let rr = avg2_channel((a >> 16).reinterpret_as_int() & 255, (b >> 16).reinterpret_as_int() & 255)
  let gg = avg2_channel((a >> 8).reinterpret_as_int() & 255, (b >> 8).reinterpret_as_int() & 255)
  let bb = avg2_channel(a.reinterpret_as_int() & 255, b.reinterpret_as_int() & 255)
  ((aa.reinterpret_as_uint() & 255U) << 24) |
  ((rr.reinterpret_as_uint() & 255U) << 16) |
  ((gg.reinterpret_as_uint() & 255U) << 8) |
  (bb.reinterpret_as_uint() & 255U)
}

///|
fn clamp255(v : Int) -> Int {
  if v < 0 { 0 } else if v > 255 { 255 } else { v }
}

///|
fn predict_argb(mode : Int, left : UInt, top : UInt, tl : UInt, tr : UInt) -> UInt {
  match mode {
    0 => 0xff000000U
    1 => left
    2 => top
    3 => tr
    4 => tl
    5 => avg2_argb(avg2_argb(left, tr), top)
    6 => avg2_argb(left, tl)
    7 => avg2_argb(left, top)
    8 => avg2_argb(tl, top)
    9 => avg2_argb(top, tr)
    10 => avg2_argb(avg2_argb(left, tl), avg2_argb(top, tr))
    11 => {
      // Select mode using Wasm 3.0 call_ref + branch hint per channel
      let mut res = 0U
      for sh = 0; sh < 32; sh = sh + 8 {
        let lc = (left >> sh).reinterpret_as_int() & 255
        let tc = (top >> sh).reinterpret_as_int() & 255
        let tlc = (tl >> sh).reinterpret_as_int() & 255
        let ch = vp8l_pred_channel_ref(0, lc, tc, tlc)
        res = res | ((ch.reinterpret_as_uint() & 255U) << sh)
      }
      res
    }
    12 => {
      // ClampedAddSubtractFull using Wasm 3.0 call_ref + branch hint
      let mut res = 0U
      for sh = 0; sh < 32; sh = sh + 8 {
        let lc = (left >> sh).reinterpret_as_int() & 255
        let tc = (top >> sh).reinterpret_as_int() & 255
        let tlc = (tl >> sh).reinterpret_as_int() & 255
        let ch = vp8l_pred_channel_ref(1, lc, tc, tlc)
        res = res | ((ch.reinterpret_as_uint() & 255U) << sh)
      }
      res
    }
    _ => {
      // Mode 13: ClampedAddSubtractHalf
      let avg = avg2_argb(left, top)
      let mut res = 0U
      for sh = 0; sh < 32; sh = sh + 8 {
        let ac = (avg >> sh).reinterpret_as_int() & 255
        let tlc = (tl >> sh).reinterpret_as_int() & 255
        let ch = clamp255(ac + ((ac - tlc) / 2))
        res = res | ((ch.reinterpret_as_uint() & 255U) << sh)
      }
      res
    }
  }
}

///|
fn add_pixels_mod256(a : UInt, b : UInt) -> UInt {
  let aa = (((a >> 24) + (b >> 24)) & 255U) << 24
  let rr = (((a >> 16) + (b >> 16)) & 255U) << 16
  let gg = (((a >> 8) + (b >> 8)) & 255U) << 8
  let bb = (a + b) & 255U
  aa | rr | gg | bb
}

///|
fn sub_pixels_mod256(a : UInt, b : UInt) -> UInt {
  let aa = (((a >> 24) - (b >> 24)) & 255U) << 24
  let rr = (((a >> 16) - (b >> 16)) & 255U) << 16
  let gg = (((a >> 8) - (b >> 8)) & 255U) << 8
  let bb = (a - b) & 255U
  aa | rr | gg | bb
}

///|
pub fn apply_predictor_inverse(
  pixels : FixedArray[UInt],
  w : Int,
  h : Int,
  size_bits : Int,
  modes : FixedArray[UInt],
  modes_w : Int,
) -> Unit {
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      let res = pixels[idx]
      let pred = if x == 0 && y == 0 {
        0xff000000U
      } else if y == 0 {
        pixels[idx - 1]
      } else if x == 0 {
        pixels[idx - w]
      } else {
        let mode_idx = (y >> size_bits) * modes_w + (x >> size_bits)
        let mode = ((modes[mode_idx] >> 8) & 15U).reinterpret_as_int()
        let left = pixels[idx - 1]
        let top = pixels[idx - w]
        let tl = pixels[idx - w - 1]
        let tr = if x + 1 < w { pixels[idx - w + 1] } else { pixels[idx - w + 1] } // Note: VP8L wraps TR to leftmost of current row when x == w - 1!
        let tr_fixed = if x + 1 < w { tr } else { pixels[y * w] }
        predict_argb(mode, left, top, tl, tr_fixed)
      }
      pixels[idx] = add_pixels_mod256(res, pred)
    }
  }
}

///|
pub fn apply_predictor_forward(
  src : FixedArray[UInt],
  dst : FixedArray[UInt],
  w : Int,
  h : Int,
  size_bits : Int,
  modes : FixedArray[UInt],
  modes_w : Int,
) -> Unit {
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      let pred = if x == 0 && y == 0 {
        0xff000000U
      } else if y == 0 {
        src[idx - 1]
      } else if x == 0 {
        src[idx - w]
      } else {
        let mode_idx = (y >> size_bits) * modes_w + (x >> size_bits)
        let mode = ((modes[mode_idx] >> 8) & 15U).reinterpret_as_int()
        let left = src[idx - 1]
        let top = src[idx - w]
        let tl = src[idx - w - 1]
        let tr = if x + 1 < w { src[idx - w + 1] } else { src[y * w] }
        predict_argb(mode, left, top, tl, tr)
      }
      dst[idx] = sub_pixels_mod256(src[idx], pred)
    }
  }
}

///|
pub fn apply_subtract_green_forward(pixels : FixedArray[UInt]) -> Unit {
  for i = 0; i < pixels.length(); i = i + 1 {
    let p = pixels[i]
    let g = (p >> 8) & 255U
    let r = ((p >> 16) - g) & 255U
    let b = (p - g) & 255U
    pixels[i] = (p & 0xff00ff00U) | (r << 16) | b
  }
}

///|
pub fn apply_subtract_green_inverse(pixels : FixedArray[UInt]) -> Unit {
  for i = 0; i < pixels.length(); i = i + 1 {
    let p = pixels[i]
    let g = (p >> 8) & 255U
    let r = ((p >> 16) + g) & 255U
    let b = (p + g) & 255U
    pixels[i] = (p & 0xff00ff00U) | (r << 16) | b
  }
}

///|
fn sign_extend_8(v : UInt) -> Int {
  let x = (v & 255U).reinterpret_as_int()
  if x >= 128 { x - 256 } else { x }
}

///|
fn color_transform_delta(t : Int, c : Int) -> Int {
  (t * c) >> 5
}

///|
pub fn apply_cross_color_inverse(
  pixels : FixedArray[UInt],
  w : Int,
  h : Int,
  size_bits : Int,
  cc_map : FixedArray[UInt],
  cc_w : Int,
) -> Unit {
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      let p = pixels[idx]
      let m = cc_map[(y >> size_bits) * cc_w + (x >> size_bits)]
      let g2r = sign_extend_8(m)
      let g2b = sign_extend_8(m >> 8)
      let r2b = sign_extend_8(m >> 16)

      let g = sign_extend_8(p >> 8)
      let mut r = ((p >> 16) & 255U).reinterpret_as_int()
      let mut b = (p & 255U).reinterpret_as_int()

      r = (r + color_transform_delta(g2r, g)) & 255
      b = (b + color_transform_delta(g2b, g)) & 255
      let r_signed = if r >= 128 { r - 256 } else { r }
      b = (b + color_transform_delta(r2b, r_signed)) & 255

      pixels[idx] = (p & 0xff00ff00U) |
      ((r.reinterpret_as_uint() & 255U) << 16) |
      (b.reinterpret_as_uint() & 255U)
    }
  }
}

///|
pub fn apply_cross_color_forward(
  pixels : FixedArray[UInt],
  w : Int,
  h : Int,
  size_bits : Int,
  cc_map : FixedArray[UInt],
  cc_w : Int,
) -> Unit {
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      let p = pixels[idx]
      let m = cc_map[(y >> size_bits) * cc_w + (x >> size_bits)]
      let g2r = sign_extend_8(m)
      let g2b = sign_extend_8(m >> 8)
      let r2b = sign_extend_8(m >> 16)

      let g = sign_extend_8(p >> 8)
      let r_orig = ((p >> 16) & 255U).reinterpret_as_int()
      let r_signed = if r_orig >= 128 { r_orig - 256 } else { r_orig }
      let b_orig = (p & 255U).reinterpret_as_int()

      let r = (r_orig - color_transform_delta(g2r, g)) & 255
      let b = (b_orig - color_transform_delta(g2b, g) - color_transform_delta(r2b, r_signed)) & 255

      pixels[idx] = (p & 0xff00ff00U) |
      ((r.reinterpret_as_uint() & 255U) << 16) |
      (b.reinterpret_as_uint() & 255U)
    }
  }
}

///|
pub fn apply_color_indexing_inverse(
  packed : FixedArray[UInt],
  packed_w : Int,
  out_w : Int,
  h : Int,
  palette : FixedArray[UInt],
) -> FixedArray[UInt] {
  let pal_size = palette.length()
  let width_bits = if pal_size <= 2 {
    3
  } else if pal_size <= 4 {
    2
  } else if pal_size <= 16 {
    1
  } else {
    0
  }
  let bits_per_pixel = 8 >> width_bits
  let mask = (1 << bits_per_pixel) - 1
  let pixels_per_word = 1 << width_bits
  let out = FixedArray::make(out_w * h, 0U)

  for y = 0; y < h; y = y + 1 {
    for x = 0; x < out_w; x = x + 1 {
      let src_x = x >> width_bits
      let sub = x & (pixels_per_word - 1)
      let word = packed[y * packed_w + src_x]
      let green = ((word >> 8) & 255U).reinterpret_as_int()
      let idx = (green >> (sub * bits_per_pixel)) & mask
      out[y * out_w + x] = if idx < pal_size { palette[idx] } else { 0U }
    }
  }
  out
}
