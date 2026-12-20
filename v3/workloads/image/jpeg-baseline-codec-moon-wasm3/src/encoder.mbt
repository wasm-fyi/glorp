/// Baseline JFIF JPEG encoder (RGB8 -> YCbCr 4:2:0 -> AAN FDCT -> ZigZag + DHT).

fn write_dqt(bw : BitWriter, id : Int, qt : FixedArray[Int]) -> Unit {
  bw.write_u16_be(0xFFDB)
  bw.write_u16_be(67)
  bw.write_byte(id & 0x0F)
  for i = 0; i < 64; i = i + 1 {
    bw.write_byte(qt[zigzag[i]])
  }
}

fn write_dht(
  bw : BitWriter,
  cls_id : Int,
  bits : FixedArray[Int],
  vals : FixedArray[Int]
) -> Unit {
  bw.write_u16_be(0xFFC4)
  bw.write_u16_be(2 + 1 + 16 + vals.length())
  bw.write_byte(cls_id)
  for i = 0; i < 16; i = i + 1 {
    bw.write_byte(bits[i])
  }
  for i = 0; i < vals.length(); i = i + 1 {
    bw.write_byte(vals[i])
  }
}

fn encode_block(
  bw : BitWriter,
  block : FixedArray[Int],
  qt : FixedArray[Int],
  dc_enc : HuffEncTable,
  ac_enc : HuffEncTable,
  prev_dc : Int,
  work : FixedArray[Int],
  qblock : FixedArray[Int]
) -> Int {
  fdct_quantize_8x8(block, qt, work, qblock)

  // DC differential encoding
  let dc = qblock[0]
  let diff = dc - prev_dc
  let (dc_cat, dc_bits) = bit_category(diff)
  bw.write_bits(dc_enc.codes[dc_cat], dc_enc.lens[dc_cat])
  if dc_cat > 0 {
    bw.write_bits(dc_bits, dc_cat)
  }

  // AC ZigZag RLE encoding
  let mut zero_run = 0
  let mut last_nz = 0
  for k = 63; k >= 1; k = k - 1 {
    if qblock[zigzag[k]] != 0 {
      last_nz = k
      break
    }
  }

  for k = 1; k <= last_nz; k = k + 1 {
    let ac = qblock[zigzag[k]]
    if ac == 0 {
      zero_run = zero_run + 1
    } else {
      while zero_run >= 16 {
        // ZRL (15 zeros + 0)
        bw.write_bits(ac_enc.codes[0xF0], ac_enc.lens[0xF0])
        zero_run = zero_run - 16
      }
      let (ac_cat, ac_bits) = bit_category(ac)
      let sym = (zero_run << 4) | ac_cat
      bw.write_bits(ac_enc.codes[sym], ac_enc.lens[sym])
      bw.write_bits(ac_bits, ac_cat)
      zero_run = 0
    }
  }

  if last_nz < 63 {
    // EOB
    bw.write_bits(ac_enc.codes[0x00], ac_enc.lens[0x00])
  }

  dc
}

pub fn encode_jpeg_baseline(
  rgb : FixedArray[Int],
  width : Int,
  height : Int,
  quality : Int
) -> Array[Byte] {
  let qt_y = scale_quant_table(std_luma_quant, quality)
  let qt_c = scale_quant_table(std_chroma_quant, quality)
  let dc_y_enc = build_huff_enc(dc_luma_bits, dc_luma_vals)
  let dc_c_enc = build_huff_enc(dc_chroma_bits, dc_chroma_vals)
  let ac_y_enc = build_huff_enc(ac_luma_bits, ac_luma_vals)
  let ac_c_enc = build_huff_enc(ac_chroma_bits, ac_chroma_vals)

  let bw = BitWriter::new()

  // SOI + APP0 (JFIF 1.01)
  bw.write_u16_be(0xFFD8)
  bw.write_u16_be(0xFFE0)
  bw.write_u16_be(16)
  bw.write_byte(0x4A); bw.write_byte(0x46); bw.write_byte(0x49); bw.write_byte(0x46); bw.write_byte(0x00)
  bw.write_byte(1); bw.write_byte(1); bw.write_byte(0)
  bw.write_u16_be(1); bw.write_u16_be(1); bw.write_byte(0); bw.write_byte(0)

  // DQT (Y=0, C=1)
  write_dqt(bw, 0, qt_y)
  write_dqt(bw, 1, qt_c)

  // SOF0 (Baseline DCT, 3 components, 4:2:0)
  bw.write_u16_be(0xFFC0)
  bw.write_u16_be(17)
  bw.write_byte(8)
  bw.write_u16_be(height)
  bw.write_u16_be(width)
  bw.write_byte(3)
  bw.write_byte(1); bw.write_byte(0x22); bw.write_byte(0) // Y: 2x2, QT 0
  bw.write_byte(2); bw.write_byte(0x11); bw.write_byte(1) // Cb: 1x1, QT 1
  bw.write_byte(3); bw.write_byte(0x11); bw.write_byte(1) // Cr: 1x1, QT 1

  // DHT tables
  write_dht(bw, 0x00, dc_luma_bits, dc_luma_vals)
  write_dht(bw, 0x10, ac_luma_bits, ac_luma_vals)
  write_dht(bw, 0x01, dc_chroma_bits, dc_chroma_vals)
  write_dht(bw, 0x11, ac_chroma_bits, ac_chroma_vals)

  // SOS
  bw.write_u16_be(0xFFDA)
  bw.write_u16_be(12)
  bw.write_byte(3)
  bw.write_byte(1); bw.write_byte(0x00)
  bw.write_byte(2); bw.write_byte(0x11)
  bw.write_byte(3); bw.write_byte(0x11)
  bw.write_byte(0); bw.write_byte(63); bw.write_byte(0)

  // Convert RGB to planar Y, Cb, Cr (full res then 2x2 box subsample for Cb/Cr)
  let npix = width * height
  let y_plane = FixedArray::make(npix, 0)
  let cb_plane = FixedArray::make(npix, 0)
  let cr_plane = FixedArray::make(npix, 0)
  for i = 0; i < npix; i = i + 1 {
    let r = rgb[i * 3 + 0]
    let g = rgb[i * 3 + 1]
    let b = rgb[i * 3 + 2]
    y_plane[i] = clamp_u8(((77 * r + 150 * g + 29 * b + 128) >> 8))
    cb_plane[i] = clamp_u8(((-43 * r - 85 * g + 128 * b + 128) >> 8) + 128)
    cr_plane[i] = clamp_u8(((128 * r - 107 * g - 21 * b + 128) >> 8) + 128)
  }

  let mcu_w = (width + 15) / 16
  let mcu_h = (height + 15) / 16
  let block = FixedArray::make(64, 0)
  let work = FixedArray::make(64, 0)
  let qblock = FixedArray::make(64, 0)

  let mut prev_dc_y = 0
  let mut prev_dc_cb = 0
  let mut prev_dc_cr = 0

  for my = 0; my < mcu_h; my = my + 1 {
    for mx = 0; mx < mcu_w; mx = mx + 1 {
      let base_x = mx * 16
      let base_y = my * 16

      // 4 Y blocks (TL, TR, BL, BR)
      for by = 0; by < 2; by = by + 1 {
        for bx = 0; bx < 2; bx = bx + 1 {
          let ox = base_x + bx * 8
          let oy = base_y + by * 8
          for py = 0; py < 8; py = py + 1 {
            let sy = if oy + py < height { oy + py } else { height - 1 }
            for px = 0; px < 8; px = px + 1 {
              let sx = if ox + px < width { ox + px } else { width - 1 }
              block[py * 8 + px] = y_plane[sy * width + sx]
            }
          }
          prev_dc_y = encode_block(bw, block, qt_y, dc_y_enc, ac_y_enc, prev_dc_y, work, qblock)
        }
      }

      // 1 Cb block (2x2 average)
      for py = 0; py < 8; py = py + 1 {
        let sy0 = if base_y + py * 2 < height { base_y + py * 2 } else { height - 1 }
        let sy1 = if sy0 + 1 < height { sy0 + 1 } else { sy0 }
        for px = 0; px < 8; px = px + 1 {
          let sx0 = if base_x + px * 2 < width { base_x + px * 2 } else { width - 1 }
          let sx1 = if sx0 + 1 < width { sx0 + 1 } else { sx0 }
          let avg = (cb_plane[sy0 * width + sx0] + cb_plane[sy0 * width + sx1] +
            cb_plane[sy1 * width + sx0] + cb_plane[sy1 * width + sx1] + 2) >> 2
          block[py * 8 + px] = avg
        }
      }
      prev_dc_cb = encode_block(bw, block, qt_c, dc_c_enc, ac_c_enc, prev_dc_cb, work, qblock)

      // 1 Cr block (2x2 average)
      for py = 0; py < 8; py = py + 1 {
        let sy0 = if base_y + py * 2 < height { base_y + py * 2 } else { height - 1 }
        let sy1 = if sy0 + 1 < height { sy0 + 1 } else { sy0 }
        for px = 0; px < 8; px = px + 1 {
          let sx0 = if base_x + px * 2 < width { base_x + px * 2 } else { width - 1 }
          let sx1 = if sx0 + 1 < width { sx0 + 1 } else { sx0 }
          let avg = (cr_plane[sy0 * width + sx0] + cr_plane[sy0 * width + sx1] +
            cr_plane[sy1 * width + sx0] + cr_plane[sy1 * width + sx1] + 2) >> 2
          block[py * 8 + px] = avg
        }
      }
      prev_dc_cr = encode_block(bw, block, qt_c, dc_c_enc, ac_c_enc, prev_dc_cr, work, qblock)
    }
  }

  bw.flush_bits()
  bw.write_u16_be(0xFFD9) // EOI
  bw.buf
}
