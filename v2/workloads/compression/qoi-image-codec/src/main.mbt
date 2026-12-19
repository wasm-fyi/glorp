fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv1a_bytes(h : UInt64, buf : FixedArray[Byte], len : Int) -> UInt64 {
  let mut x = h
  for i = 0; i < len; i = i + 1 {
    x = (x ^ buf[i].to_int().to_uint64()) * 1099511628211UL
  }
  x
}

fn make_test_image(width : Int, height : Int, channels : Int, variant : Int) -> FixedArray[Byte] {
  let buf = FixedArray::make(width * height * channels, b'\x00')
  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      let off = (y * width + x) * channels
      if variant == 0 {
        // UI blocks with flat runs + gradients
        if (x / 16 + y / 16) % 3 == 0 {
          buf[off] = b'\x20'
          buf[off + 1] = b'\x40'
          buf[off + 2] = b'\x80'
          if channels == 4 { buf[off + 3] = b'\xFF' }
        } else {
          buf[off] = ((x * 2 + y) & 0xFF).to_byte()
          buf[off + 1] = ((x + y * 2) & 0xFF).to_byte()
          buf[off + 2] = ((y * 3) & 0xFF).to_byte()
          if channels == 4 { buf[off + 3] = (200 + ((x + y) & 0x37)).to_byte() }
        }
      } else if variant == 1 {
        // Smooth plasma RGB for LUMA & DIFF opcodes
        let r = ((x * 3 + y * 2) + ((x ^ y) & 7)) & 0xFF
        let g = ((x * 2 + y * 3) + ((x & 3) * 2)) & 0xFF
        let b = ((255 - x * 2 + y) + ((y & 3) * 2)) & 0xFF
        buf[off] = r.to_byte()
        buf[off + 1] = g.to_byte()
        buf[off + 2] = b.to_byte()
      } else {
        // Palette-heavy sprite tiles for INDEX + RGBA opcodes
        let pal = ((x >> 2) * 7 + (y >> 2) * 13) & 15
        buf[off] = ((pal * 17) & 0xFF).to_byte()
        buf[off + 1] = ((pal * 37 + 19) & 0xFF).to_byte()
        buf[off + 2] = ((pal * 53 + 71) & 0xFF).to_byte()
        if channels == 4 {
          buf[off + 3] = if pal % 4 == 0 { b'\x80' } else { b'\xFF' }
        }
      }
    }
  }
  buf
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 14695981039346656037UL

  let specs : Array[(Int, Int, Int, Int)] = [
    (96, 96, 4, 0),
    (96, 96, 3, 1),
    (64, 64, 4, 2),
  ]

  for s = 0; s < specs.length(); s = s + 1 {
    let (w, hgt, ch, variant) = specs[s]
    let raw = make_test_image(w, hgt, ch, variant)
    let (encoded, enc_len, op_stats) = qoi_encode(raw, w, hgt, ch, 0)
    h = fnv1a_u64(h, enc_len.to_uint64())
    h = fnv1a_u64(h, op_stats)

    let (hdr, decoded, ok) = qoi_decode(encoded, enc_len)
    if !ok || hdr.width != w || hdr.height != hgt || hdr.channels != ch {
      return 0xDEAD0001UL
    }

    let raw_len = w * hgt * ch
    for i = 0; i < raw_len; i = i + 1 {
      if raw[i] != decoded[i] {
        return 0xDEAD0002UL
      }
    }

    h = fnv1a_bytes(h, encoded, enc_len)
    h = fnv1a_bytes(h, decoded, raw_len)
  }

  h
}
