// JPEG-XL Modular Spatial Predictors & Pixel Property Extraction (typed-function-references dispatch)

pub const NUM_PREDICTORS : Int = 8
pub const NUM_PROPS : Int = 8

fn iabs(v : Int) -> Int {
  if v < 0 { -v } else { v }
}

fn clamp3(v : Int, a : Int, b : Int) -> Int {
  let lo = if a < b { a } else { b }
  let hi = if a > b { a } else { b }
  if v < lo { lo } else if v > hi { hi } else { v }
}

// Predictor signature: (w_px, n_px, nw_px, ne_px, ww_px, nn_px) -> Int
pub fn build_predictor_table() -> Array[(Int, Int, Int, Int, Int, Int) -> Int] {
  [
    // 0: Zero
    fn(_w, _n, _nw, _ne, _ww, _nn) { 0 },
    // 1: West
    fn(w, _n, _nw, _ne, _ww, _nn) { w },
    // 2: North
    fn(_w, n, _nw, _ne, _ww, _nn) { n },
    // 3: Avg(W, N)
    fn(w, n, _nw, _ne, _ww, _nn) { (w + n) >> 1 },
    // 4: Select / Paeth-like gradient selector
    fn(w, n, nw, _ne, _ww, _nn) {
      let p = w + n - nw
      let dw = iabs(p - w)
      let dn = iabs(p - n)
      if dw < dn { w } else { n }
    },
    // 5: Clamped Gradient (LOCO-I / MED)
    fn(w, n, nw, _ne, _ww, _nn) { clamp3(w + n - nw, w, n) },
    // 6: (W + NE) / 2
    fn(w, _n, _nw, ne, _ww, _nn) { (w + ne) >> 1 },
    // 7: Weighted extrapolation ((6*W - 2*WW + 6*N - 2*NN + 4) >> 3)
    fn(w, n, _nw, _ne, ww, nn) { (6 * w - 2 * ww + 6 * n - 2 * nn + 4) >> 3 },
  ]
}

pub fn get_neighbors(
  plane : Array[Int],
  w : Int,
  x : Int,
  y : Int,
) -> (Int, Int, Int, Int, Int, Int) {
  let west = if x > 0 { plane[y * w + x - 1] } else if y > 0 { plane[(y - 1) * w + x] } else { 0 }
  let north = if y > 0 { plane[(y - 1) * w + x] } else { west }
  let nw = if x > 0 && y > 0 { plane[(y - 1) * w + x - 1] } else { west }
  let ne = if x + 1 < w && y > 0 { plane[(y - 1) * w + x + 1] } else { north }
  let ww = if x > 1 { plane[y * w + x - 2] } else { west }
  let nn = if y > 1 { plane[(y - 2) * w + x] } else { north }
  (west, north, nw, ne, ww, nn)
}

pub fn extract_properties(
  ch : Int,
  x : Int,
  y : Int,
  w : Int,
  h : Int,
  west : Int,
  north : Int,
  nw : Int,
  ww : Int,
  nn : Int,
  prev_err : Int,
) -> Array[Int] {
  // 8 Modular properties:
  // 0: channel, 1: subband_tag (0=LL, 1=HL, 2=LH, 3=HH), 2: |N|, 3: |W|,
  // 4: N, 5: W, 6: |W + N - NW|, 7: |prev_err| + |W - WW| + |N - NN|
  let sb = (if x >= w / 2 { 1 } else { 0 }) + (if y >= h / 2 { 2 } else { 0 })
  [
    ch,
    sb,
    iabs(north),
    iabs(west),
    north,
    west,
    iabs(west + north - nw),
    iabs(prev_err) + iabs(west - ww) + iabs(north - nn),
  ]
}

// Hybrid-uint token encoding (split_exponent = 4) mapping signed residuals to (token, extra_bits, extra_val)
pub fn pack_signed(v : Int) -> Int {
  if v >= 0 { v << 1 } else { ((-v) << 1) - 1 }
}

pub fn unpack_signed(u : Int) -> Int {
  if (u & 1) == 0 { u >> 1 } else { -((u + 1) >> 1) }
}

pub fn encode_hybrid_uint(u : Int) -> (Int, Int, Int) {
  if u < 16 {
    return (u, 0, 0)
  }
  let mut bits = 0
  let mut tmp = u
  while tmp >= 16 {
    tmp = tmp >> 1
    bits = bits + 1
  }
  // tmp is in [8..15], MSB of shifted part is 8 (bit 3)
  let token = 16 + ((bits - 1) << 3) + (tmp - 8)
  let extra_mask = (1 << bits) - 1
  let extra_val = u & extra_mask
  (token, bits, extra_val)
}

pub fn hybrid_extra_bits(token : Int) -> Int {
  if token < 16 { 0 } else { 1 + ((token - 16) >> 3) }
}

pub fn decode_hybrid_uint(token : Int, extra_val : Int) -> Int {
  if token < 16 {
    return token
  }
  let bits = 1 + ((token - 16) >> 3)
  let msb = 8 + ((token - 16) & 7)
  (msb << bits) | extra_val
}
