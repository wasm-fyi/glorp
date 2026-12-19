///|
/// VP8L ARGB Color Cache, 120-entry 2D Distance Map, Prefix Coding, and LZ77 Encoder/Decoder.

extern "wasm" fn vp8l_cache_hash_hinted(argb : UInt, cache_bits : Int) -> Int = "vp8l_hints" "vp8l_cache_hash_hinted"

///|
pub struct ColorCache {
  bits : Int
  colors : FixedArray[UInt]
}

///|
pub fn ColorCache::new(bits : Int) -> ColorCache {
  let sz = if bits > 0 { 1 << bits } else { 1 }
  { bits, colors: FixedArray::make(sz, 0U) }
}

///|
pub fn ColorCache::insert(self : ColorCache, argb : UInt) -> Unit {
  if self.bits > 0 {
    let idx = vp8l_cache_hash_hinted(argb, self.bits)
    self.colors[idx] = argb
  }
}

///|
pub fn ColorCache::lookup(self : ColorCache, key : Int) -> UInt {
  self.colors[key]
}

///|
pub fn ColorCache::probe(self : ColorCache, argb : UInt) -> Int {
  if self.bits <= 0 {
    return -1
  }
  let idx = vp8l_cache_hash_hinted(argb, self.bits)
  if self.colors[idx] == argb { idx } else { -1 }
}

///|
let k_dist_map_x : FixedArray[Int] = [
   0,  1,  1, -1,  0,  2,  1, -1,  2, -2,  2, -2,  0,  3,  1, -1,
   3, -3,  3, -3,  2, -2,  2, -2,  0,  4,  1, -1,  4, -4,  4, -4,
   3, -3,  2, -2,  3, -3,  4, -4,  0,  5,  1, -1,  5, -5,  5, -5,
   2, -2,  5, -5,  4, -4,  3, -3,  3, -3,  4, -4,  0,  6,  1, -1,
   6, -6,  6, -6,  2, -2,  6, -6,  5, -5,  5, -5,  3, -3,  4, -4,
   4, -4,  6, -6,  3, -3,  0,  7,  1, -1,  7, -7,  5, -5,  7, -7,
   2, -2,  6, -6,  7, -7,  6, -6,  3, -3,  5, -5,  5, -5,  7, -7,
   4, -4,  4, -4,  6, -6,  7, -7,
]

///|
let k_dist_map_y : FixedArray[Int] = [
   1,  0,  1,  1,  2,  0,  2,  2,  1,  1,  2,  2,  3,  0,  3,  3,
   1,  1,  2,  2,  3,  3,  4,  4,  4,  0,  4,  4,  1,  1,  2,  2,
   3,  3,  4,  4,  5,  5,  3,  3,  5,  0,  5,  5,  1,  1,  2,  2,
   5,  5,  3,  3,  4,  4,  4,  4,  5,  5,  5,  5,  6,  0,  6,  6,
   1,  1,  2,  2,  6,  6,  3,  3,  4,  4,  5,  5,  6,  6,  6,  6,
   5,  5,  4,  4,  7,  7,  7,  0,  7,  7,  1,  1,  6,  6,  2,  2,
   7,  7,  5,  5,  3,  3,  6,  6,  7,  7,  7,  7,  6,  6,  4,  4,
   7,  7,  6,  6,  7,  7,  5,  5,
]

///|
fn distance_code_to_offset(dist_code : Int, width : Int) -> Int {
  if dist_code <= 120 {
    let dx = k_dist_map_x[dist_code - 1]
    let dy = k_dist_map_y[dist_code - 1]
    let d = dy * width + dx
    if d < 1 { 1 } else { d }
  } else {
    dist_code - 120
  }
}

///|
fn read_prefix_code(sym : Int, br : BitReader) -> Int {
  if sym < 4 {
    return sym + 1
  }
  let extra_bits = (sym - 2) >> 1
  let offset = (2 + (sym & 1)) << extra_bits
  offset + br.read_bits(extra_bits) + 1
}

///|
fn encode_prefix_code(val : Int) -> (Int, Int, Int) {
  // val >= 1 -> (symbol, extra_val, extra_bits)
  if val <= 4 {
    return (val - 1, 0, 0)
  }
  let v = val - 1
  let mut hb = 0
  let mut t = v
  while t > 1 {
    t = t >> 1
    hb = hb + 1
  }
  let extra_bits = hb - 1
  let second_bit = (v >> extra_bits) & 1
  let sym = 2 + extra_bits * 2 + second_bit
  let extra_val = v & ((1 << extra_bits) - 1)
  (sym, extra_val, extra_bits)
}

///|
pub struct DecodeResult {
  pixels : FixedArray[UInt]
  width : Int
  height : Int
  cache_hits : Int
  lz77_matches : Int
}

///|
fn decode_image_data(
  br : BitReader,
  w : Int,
  h : Int,
  read_color_cache : Bool,
) -> (FixedArray[UInt], Int, Int) {
  let cache_bits = if read_color_cache {
    let has_cc = br.read_bits(1)
    if has_cc == 1 { br.read_bits(4) } else { 0 }
  } else {
    0
  }
  let cache_size = if cache_bits > 0 { 1 << cache_bits } else { 0 }
  let green_alphabet = 256 + 24 + cache_size

  if read_color_cache {
    let _meta = br.read_bits(1) // 0 = single global Huffman group
  }

  let t_green = read_huff_table(br, green_alphabet)
  let t_red = read_huff_table(br, 256)
  let t_blue = read_huff_table(br, 256)
  let t_alpha = read_huff_table(br, 256)
  let t_dist = read_huff_table(br, 40)

  let total = w * h
  let out = FixedArray::make(total, 0U)
  let cc = ColorCache::new(cache_bits)
  let mut cache_hits = 0
  let mut lz77_matches = 0
  let mut i = 0

  while i < total {
    let sym = t_green.read_symbol(br)
    if sym < 256 {
      let r = t_red.read_symbol(br)
      let b = t_blue.read_symbol(br)
      let a = t_alpha.read_symbol(br)
      let argb = ((a.reinterpret_as_uint() & 255U) << 24) |
      ((r.reinterpret_as_uint() & 255U) << 16) |
      ((sym.reinterpret_as_uint() & 255U) << 8) |
      (b.reinterpret_as_uint() & 255U)
      out[i] = argb
      cc.insert(argb)
      i = i + 1
    } else if sym < 256 + 24 {
      let length = read_prefix_code(sym - 256, br)
      let dist_sym = t_dist.read_symbol(br)
      let dist_code = read_prefix_code(dist_sym, br)
      let offset = distance_code_to_offset(dist_code, w)
      lz77_matches = lz77_matches + 1
      for _k = 0; _k < length && i < total; _k = _k + 1 {
        let px = out[i - offset]
        out[i] = px
        cc.insert(px)
        i = i + 1
      }
    } else {
      let key = sym - 256 - 24
      let px = cc.lookup(key)
      out[i] = px
      cc.insert(px)
      cache_hits = cache_hits + 1
      i = i + 1
    }
  }
  (out, cache_hits, lz77_matches)
}

///|
fn encode_image_data(
  bw : BitWriter,
  pixels : FixedArray[UInt],
  w : Int,
  h : Int,
  cache_bits : Int,
  write_cc_header : Bool,
) -> Unit {
  let n = w * h
  let cache_size = if cache_bits > 0 { 1 << cache_bits } else { 0 }
  let green_alphabet = 256 + 24 + cache_size

  if write_cc_header {
    if cache_bits > 0 {
      bw.write_bits(1, 1)
      bw.write_bits(cache_bits, 4)
    } else {
      bw.write_bits(0, 1)
    }
    bw.write_bits(0, 1) // no meta-prefix
  }

  // Pass 1: greedy LZ77 + color-cache tokenization -> build exact symbol histograms
  // Token format: kind (0=lit, 1=lz77, 2=cache), arg0, arg1
  let tok_kind : Array[Int] = []
  let tok_a : Array[Int] = []
  let tok_b : Array[Int] = []

  let h_green = FixedArray::make(green_alphabet, 0)
  let h_red = FixedArray::make(256, 0)
  let h_blue = FixedArray::make(256, 0)
  let h_alpha = FixedArray::make(256, 0)
  let h_dist = FixedArray::make(40, 0)

  let cc = ColorCache::new(cache_bits)
  // Hash table of last seen pixel position for fast LZ77 match finding
  let ht = FixedArray::make(4096, -1)
  let mut i = 0

  while i < n {
    let cur = pixels[i]
    let p_hash = ((cur * 0x1e35a7bdU) >> 20).reinterpret_as_int() & 4095
    let prev_pos = ht[p_hash]
    ht[p_hash] = i

    let mut best_len = 0
    let mut best_off = 0
    if prev_pos >= 0 && i - prev_pos <= 2048 && pixels[prev_pos] == cur {
      let mut l = 1
      while i + l < n && l < 128 && pixels[prev_pos + l] == pixels[i + l] {
        l = l + 1
      }
      if l >= 2 {
        best_len = l
        best_off = i - prev_pos
      }
    }

    if best_len >= 2 {
      let (lsym, lx, lxb) = encode_prefix_code(best_len)
      let dist_code = best_off + 120
      let (dsym, dx, dxb) = encode_prefix_code(dist_code)
      h_green[256 + lsym] = h_green[256 + lsym] + 1
      h_dist[dsym] = h_dist[dsym] + 1
      tok_kind.push(1)
      tok_a.push((lsym << 24) | (lxb << 16) | lx)
      tok_b.push((dsym << 24) | (dxb << 16) | dx)
      for k = 0; k < best_len; k = k + 1 {
        let px = pixels[i + k]
        cc.insert(px)
        let ph = ((px * 0x1e35a7bdU) >> 20).reinterpret_as_int() & 4095
        ht[ph] = i + k
      }
      i = i + best_len
    } else {
      let hit = cc.probe(cur)
      if hit >= 0 {
        let gsym = 256 + 24 + hit
        h_green[gsym] = h_green[gsym] + 1
        tok_kind.push(2)
        tok_a.push(gsym)
        tok_b.push(0)
        cc.insert(cur)
        i = i + 1
      } else {
        let a = ((cur >> 24) & 255U).reinterpret_as_int()
        let r = ((cur >> 16) & 255U).reinterpret_as_int()
        let g = ((cur >> 8) & 255U).reinterpret_as_int()
        let b = (cur & 255U).reinterpret_as_int()
        h_green[g] = h_green[g] + 1
        h_red[r] = h_red[r] + 1
        h_blue[b] = h_blue[b] + 1
        h_alpha[a] = h_alpha[a] + 1
        tok_kind.push(0)
        tok_a.push(cur.reinterpret_as_int())
        tok_b.push(0)
        cc.insert(cur)
        i = i + 1
      }
    }
  }

  let l_green = build_code_lengths_from_hist(h_green, 14)
  let l_red = build_code_lengths_from_hist(h_red, 14)
  let l_blue = build_code_lengths_from_hist(h_blue, 14)
  let l_alpha = build_code_lengths_from_hist(h_alpha, 14)
  let l_dist = build_code_lengths_from_hist(h_dist, 14)

  write_huff_table(bw, l_green)
  write_huff_table(bw, l_red)
  write_huff_table(bw, l_blue)
  write_huff_table(bw, l_alpha)
  write_huff_table(bw, l_dist)

  let t_green = build_huff_table(l_green)
  let t_red = build_huff_table(l_red)
  let t_blue = build_huff_table(l_blue)
  let t_alpha = build_huff_table(l_alpha)
  let t_dist = build_huff_table(l_dist)

  for t = 0; t < tok_kind.length(); t = t + 1 {
    let kind = tok_kind[t]
    if kind == 0 {
      let px = tok_a[t].reinterpret_as_uint()
      let a = ((px >> 24) & 255U).reinterpret_as_int()
      let r = ((px >> 16) & 255U).reinterpret_as_int()
      let g = ((px >> 8) & 255U).reinterpret_as_int()
      let b = (px & 255U).reinterpret_as_int()
      t_green.write_symbol(bw, g)
      t_red.write_symbol(bw, r)
      t_blue.write_symbol(bw, b)
      t_alpha.write_symbol(bw, a)
    } else if kind == 1 {
      let a_pk = tok_a[t]
      let b_pk = tok_b[t]
      let lsym = (a_pk >> 24) & 255
      let lxb = (a_pk >> 16) & 255
      let lx = a_pk & 0xffff
      let dsym = (b_pk >> 24) & 255
      let dxb = (b_pk >> 16) & 255
      let dx = b_pk & 0xffff
      t_green.write_symbol(bw, 256 + lsym)
      bw.write_bits(lx, lxb)
      t_dist.write_symbol(bw, dsym)
      bw.write_bits(dx, dxb)
    } else {
      t_green.write_symbol(bw, tok_a[t])
    }
  }
}

///|
/// Encodes a 64x64 ARGB image into a compliant VP8L bitstream with transforms + color cache + LZ77.
pub fn encode_vp8l_frame(
  src : FixedArray[UInt],
  w : Int,
  h : Int,
  use_palette : Bool,
  palette : FixedArray[UInt],
) -> Bytes {
  let bw = BitWriter::new()
  // VP8L Header: 0x2f, width-1 (14b), height-1 (14b), alpha_is_used=1, version=0
  bw.write_bits(0x2f, 8)
  bw.write_bits(w - 1, 14)
  bw.write_bits(h - 1, 14)
  bw.write_bits(1, 1)
  bw.write_bits(0, 3)

  let work = FixedArray::make(w * h, 0U)
  for i = 0; i < w * h; i = i + 1 {
    work[i] = src[i]
  }

  let mut cur_w = w
  if use_palette {
    // Color-Indexing transform (type 3): pack palette indices into green channel (4-bit -> 2px/word)
    bw.write_bits(1, 1)
    bw.write_bits(3, 2)
    bw.write_bits(palette.length() - 1, 8)
    // Encode palette deltas as 1D image of size pal_len x 1
    let pal_deltas = FixedArray::make(palette.length(), 0U)
    pal_deltas[0] = palette[0]
    for p = 1; p < palette.length(); p = p + 1 {
      let a = (((palette[p] >> 24) - (palette[p - 1] >> 24)) & 255U) << 24
      let r = (((palette[p] >> 16) - (palette[p - 1] >> 16)) & 255U) << 16
      let g = (((palette[p] >> 8) - (palette[p - 1] >> 8)) & 255U) << 8
      let b = (palette[p] - palette[p - 1]) & 255U
      pal_deltas[p] = a | r | gg_mask(g) | b
    }
    encode_image_data(bw, pal_deltas, palette.length(), 1, 0, true)

    // Pack 16-entry palette indices (4 bits/pixel, width_bits=1 -> 2 pixels per green byte)
    cur_w = (w + 1) >> 1
    let packed = FixedArray::make(cur_w * h, 0U)
    for y = 0; y < h; y = y + 1 {
      for px = 0; px < cur_w; px = px + 1 {
        let x0 = px * 2
        let p0 = src[y * w + x0]
        let p1 = if x0 + 1 < w { src[y * w + x0 + 1] } else { palette[0] }
        let mut i0 = 0
        let mut i1 = 0
        for k = 0; k < palette.length(); k = k + 1 {
          if palette[k] == p0 { i0 = k }
          if palette[k] == p1 { i1 = k }
        }
        let g = ((i1 & 15) << 4) | (i0 & 15)
        packed[y * cur_w + px] = 0xff000000U | (g.reinterpret_as_uint() << 8)
      }
    }
    bw.write_bits(0, 1) // end of transforms
    encode_image_data(bw, packed, cur_w, h, 4, true)
    return bw.finish()
  }

  // Standard lossless chain: Predictor (0) -> Cross-Color (1) -> Subtract-Green (2)
  let size_bits = 3 // 8x8 tile blocks
  let bw_blocks = (cur_w + (1 << size_bits) - 1) >> size_bits
  let bh_blocks = (h + (1 << size_bits) - 1) >> size_bits

  let pred_modes = FixedArray::make(bw_blocks * bh_blocks, 0U)
  for by = 0; by < bh_blocks; by = by + 1 {
    for bx = 0; bx < bw_blocks; bx = bx + 1 {
      // Exercise diverse predictor modes (1, 2, 5, 7, 11 Select, 12 ClampedFull, 13 ClampedHalf)
      let sel = (bx * 3 + by * 5) % 7
      let mode = match sel {
        0 => 11
        1 => 12
        2 => 13
        3 => 7
        4 => 5
        5 => 1
        _ => 2
      }
      pred_modes[by * bw_blocks + bx] = 0xff000000U | (mode.reinterpret_as_uint() << 8)
    }
  }

  let cc_map = FixedArray::make(bw_blocks * bh_blocks, 0U)
  for i = 0; i < cc_map.length(); i = i + 1 {
    let g2r = 18 + (i % 7) * 3
    let g2b = 24 + (i % 5) * 2
    let r2b = 10 + (i % 3) * 4
    cc_map[i] = 0xff000000U |
    ((r2b.reinterpret_as_uint() & 255U) << 16) |
    ((g2b.reinterpret_as_uint() & 255U) << 8) |
    (g2r.reinterpret_as_uint() & 255U)
  }

  // Forward transforms in reverse decoding order: SubtractGreen -> CrossColor -> Predictor
  // Wait: decoder applies in reverse stack order! So if stream lists:
  //   Transform A (Predictor), Transform B (CrossColor), Transform C (SubtractGreen)
  // Decoder applies C, then B, then A.
  // Therefore encoder applies inverse-of-decode order: forward(A), then forward(B), then forward(C)!
  let pred_res = FixedArray::make(cur_w * h, 0U)
  apply_predictor_forward(work, pred_res, cur_w, h, size_bits, pred_modes, bw_blocks)
  apply_cross_color_forward(pred_res, cur_w, h, size_bits, cc_map, bw_blocks)
  apply_subtract_green_forward(pred_res)

  // Write Transform 0: Predictor
  bw.write_bits(1, 1)
  bw.write_bits(0, 2)
  bw.write_bits(size_bits - 2, 3)
  encode_image_data(bw, pred_modes, bw_blocks, bh_blocks, 0, true)

  // Write Transform 1: Cross-Color
  bw.write_bits(1, 1)
  bw.write_bits(1, 2)
  bw.write_bits(size_bits - 2, 3)
  encode_image_data(bw, cc_map, bw_blocks, bh_blocks, 0, true)

  // Write Transform 2: Subtract-Green
  bw.write_bits(1, 1)
  bw.write_bits(2, 2)

  // End of transforms
  bw.write_bits(0, 1)

  // Encode transformed residual image with 6-bit ARGB color cache (64 slots)
  encode_image_data(bw, pred_res, cur_w, h, 6, true)
  bw.finish()
}

///|
fn gg_mask(v : UInt) -> UInt {
  v & 0xff00U
}

///|
priv struct TransformEntry {
  kind : Int
  size_bits : Int
  data : FixedArray[UInt]
  data_w : Int
}

///|
/// Decodes a full VP8L lossless bitstream into ARGB pixels + telemetry.
pub fn decode_vp8l_frame(stream : Bytes) -> DecodeResult {
  let br = BitReader::new(stream)
  let sig = br.read_bits(8)
  if sig != 0x2f {
    return { pixels: FixedArray::make(1, 0U), width: 0, height: 0, cache_hits: 0, lz77_matches: 0 }
  }
  let width = br.read_bits(14) + 1
  let height = br.read_bits(14) + 1
  let _alpha_used = br.read_bits(1)
  let _version = br.read_bits(3)

  let transforms : Array[TransformEntry] = []
  let mut cur_w = width

  while br.read_bits(1) == 1 {
    let kind = br.read_bits(2)
    if kind == 0 || kind == 1 {
      let size_bits = br.read_bits(3) + 2
      let tw = (cur_w + (1 << size_bits) - 1) >> size_bits
      let th = (height + (1 << size_bits) - 1) >> size_bits
      let (tdata, _, _) = decode_image_data(br, tw, th, true)
      transforms.push({ kind, size_bits, data: tdata, data_w: tw })
    } else if kind == 2 {
      transforms.push({ kind, size_bits: 0, data: FixedArray::make(1, 0U), data_w: 0 })
    } else {
      let pal_size = br.read_bits(8) + 1
      let (pal_deltas, _, _) = decode_image_data(br, pal_size, 1, true)
      let palette = FixedArray::make(pal_size, 0U)
      palette[0] = pal_deltas[0]
      for p = 1; p < pal_size; p = p + 1 {
        let prev = palette[p - 1]
        let d = pal_deltas[p]
        let a = (((prev >> 24) + (d >> 24)) & 255U) << 24
        let r = (((prev >> 16) + (d >> 16)) & 255U) << 16
        let g = (((prev >> 8) + (d >> 8)) & 255U) << 8
        let b = (prev + d) & 255U
        palette[p] = a | r | g | b
      }
      transforms.push({ kind: 3, size_bits: cur_w, data: palette, data_w: cur_w })
      let width_bits = if pal_size <= 2 { 3 } else if pal_size <= 4 { 2 } else if pal_size <= 16 { 1 } else { 0 }
      cur_w = (cur_w + (1 << width_bits) - 1) >> width_bits
    }
  }

  let (pixels0, cache_hits, lz77_matches) = decode_image_data(br, cur_w, height, true)
  let mut pixels = pixels0

  // Inverse transforms in reverse order
  let mut idx = transforms.length() - 1
  while idx >= 0 {
    let tr = transforms[idx]
    if tr.kind == 0 {
      apply_predictor_inverse(pixels, cur_w, height, tr.size_bits, tr.data, tr.data_w)
    } else if tr.kind == 1 {
      apply_cross_color_inverse(pixels, cur_w, height, tr.size_bits, tr.data, tr.data_w)
    } else if tr.kind == 2 {
      apply_subtract_green_inverse(pixels)
    } else if tr.kind == 3 {
      pixels = apply_color_indexing_inverse(pixels, cur_w, tr.data_w, height, tr.data)
      cur_w = tr.data_w
    }
    idx = idx - 1
  }

  { pixels, width, height, cache_hits, lz77_matches }
}
