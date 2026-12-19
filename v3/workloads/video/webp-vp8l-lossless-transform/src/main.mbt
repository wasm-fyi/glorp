///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn synth_argb_frame(w : Int, h : Int, frame_idx : Int) -> FixedArray[UInt] {
  let out = FixedArray::make(w * h, 0U)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let mut r = (x * 4 + frame_idx * 17) & 255
      let mut g = (y * 4 + frame_idx * 11) & 255
      let mut b = ((x + y) * 2 + frame_idx * 23) & 255
      let mut a = 255

      // Sharp repeating UI sprite strips to exercise LZ77 backward matches & color cache
      if x >= 12 && x < 44 && y >= 14 && y < 38 {
        let tile = ((x - 12) >> 2) ^ ((y - 14) >> 2)
        if (tile & 1) == 0 {
          r = 220
          g = 180
          b = 64
        } else {
          r = 48
          g = 96
          b = 176
          a = 240
        }
      }
      out[y * w + x] = (a.reinterpret_as_uint() << 24) |
      (r.reinterpret_as_uint() << 16) |
      (g.reinterpret_as_uint() << 8) |
      b.reinterpret_as_uint()
    }
  }
  out
}

///|
fn build_palette_frame(w : Int, h : Int) -> (FixedArray[UInt], FixedArray[UInt]) {
  let pal : FixedArray[UInt] = [
    0xff101820U, 0xff283848U, 0xff406080U, 0xff7090b0U,
    0xffe0b040U, 0xffd06030U, 0xff50b070U, 0xfff0f0e8U,
    0xff904090U, 0xff2080a0U, 0xffa0c040U, 0xff604030U,
    0xffc0c0c8U, 0xff303038U, 0xffe86080U, 0xff184828U,
  ]
  let out = FixedArray::make(w * h, 0U)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let bump = if (x & 3) == 0 { 1 } else { 0 }
      let pidx = ((x >> 2) + (y >> 2) * 3 + bump) & 15
      out[y * w + x] = pal[pidx]
    }
  }
  (out, pal)
}

///|
pub fn benchmark() -> UInt64 {
  let w = 64
  let h = 64
  let mut digest = 14695981039346656037UL
  let empty_pal : FixedArray[UInt] = []

  // Frames 0, 1, 2: full Predictor + Cross-Color + Subtract-Green + Color-Cache + LZ77
  for f = 0; f < 3; f = f + 1 {
    let orig = synth_argb_frame(w, h, f)
    let encoded = encode_vp8l_frame(orig, w, h, false, empty_pal)
    let decoded = decode_vp8l_frame(encoded)

    if decoded.width != w || decoded.height != h {
      return 0UL
    }
    let mut mismatch = 0
    for i = 0; i < w * h; i = i + 1 {
      if decoded.pixels[i] != orig[i] {
        mismatch = mismatch + 1
      }
      if (i & 7) == 0 {
        digest = mix64(digest, decoded.pixels[i].to_uint64())
      }
    }
    if mismatch != 0 {
      return 0xdeadbeefUL
    }
    digest = mix64(digest, encoded.length().to_uint64())
    digest = mix64(digest, decoded.cache_hits.to_uint64())
    digest = mix64(digest, decoded.lz77_matches.to_uint64())
  }

  // Frame 3: Color-Indexing (4-bit palette packing) + LZ77 + Color-Cache
  let (pal_img, pal) = build_palette_frame(w, h)
  let enc_pal = encode_vp8l_frame(pal_img, w, h, true, pal)
  let dec_pal = decode_vp8l_frame(enc_pal)
  if dec_pal.width != w || dec_pal.height != h {
    return 0UL
  }
  for i = 0; i < w * h; i = i + 1 {
    if dec_pal.pixels[i] != pal_img[i] {
      return 0xdeadbeefUL
    }
    if (i & 7) == 0 {
      digest = mix64(digest, dec_pal.pixels[i].to_uint64())
    }
  }
  digest = mix64(digest, enc_pal.length().to_uint64())
  digest = mix64(digest, dec_pal.cache_hits.to_uint64())
  digest = mix64(digest, dec_pal.lz77_matches.to_uint64())
  digest
}
