/// Baseline JFIF JPEG decoder parsing markers, DQT, SOF0, DHT, SOS and reconstructing RGB8.

pub struct DecodedImage {
  width : Int
  height : Int
  rgb : FixedArray[Int]
}

fn read_u16_be(data : Array[Byte], pos : Int) -> Int {
  (data[pos].to_int() << 8) | data[pos + 1].to_int()
}

fn decode_block(
  br : BitReader,
  qt : FixedArray[Int],
  dc_dec : HuffDecTable,
  ac_dec : HuffDecTable,
  prev_dc : Int,
  qblock : FixedArray[Int],
  work : FixedArray[Int],
  out_px : FixedArray[Int]
) -> Int {
  for i = 0; i < 64; i = i + 1 {
    qblock[i] = 0
  }

  let dc_cat = br.huff_decode(dc_dec)
  let dc_diff = if dc_cat > 0 { extend_sign(br.read_bits(dc_cat), dc_cat) } else { 0 }
  let dc = prev_dc + dc_diff
  qblock[0] = dc

  let mut k = 1
  while k < 64 {
    let sym = br.huff_decode(ac_dec)
    if sym == 0x00 {
      break
    }
    if sym == 0xF0 {
      k = k + 16
      continue
    }
    let run = (sym >> 4) & 0x0F
    let size = sym & 0x0F
    k = k + run
    if k >= 64 {
      break
    }
    let ac = if size > 0 { extend_sign(br.read_bits(size), size) } else { 0 }
    qblock[zigzag[k]] = ac
    k = k + 1
  }

  dequantize_idct_8x8(qblock, qt, work, out_px)
  dc
}

pub fn decode_jpeg_baseline(data : Array[Byte]) -> DecodedImage {
  let qtables : FixedArray[FixedArray[Int]] = [
    FixedArray::make(64, 16),
    FixedArray::make(64, 16),
  ]
  let dc_tables : FixedArray[HuffDecTable] = [
    build_huff_dec(dc_luma_bits, dc_luma_vals),
    build_huff_dec(dc_chroma_bits, dc_chroma_vals),
  ]
  let ac_tables : FixedArray[HuffDecTable] = [
    build_huff_dec(ac_luma_bits, ac_luma_vals),
    build_huff_dec(ac_chroma_bits, ac_chroma_vals),
  ]

  let mut width = 0
  let mut height = 0
  let mut pos = 0
  let mut scan_start = 0

  while pos + 1 < data.length() {
    if data[pos].to_int() != 0xFF {
      pos = pos + 1
      continue
    }
    let marker = data[pos + 1].to_int()
    pos = pos + 2
    if marker == 0xD8 {
      continue // SOI
    }
    if marker == 0xD9 {
      break // EOI
    }
    if pos + 2 > data.length() {
      break
    }
    let seg_len = read_u16_be(data, pos)
    if marker == 0xDB {
      // DQT
      let mut p = pos + 2
      let end_p = pos + seg_len
      while p < end_p {
        let pq_tq = data[p].to_int()
        let tq = pq_tq & 0x0F
        p = p + 1
        if tq < 2 {
          for i = 0; i < 64; i = i + 1 {
            qtables[tq][zigzag[i]] = data[p + i].to_int()
          }
        }
        p = p + 64
      }
    } else if marker == 0xC0 {
      // SOF0
      height = read_u16_be(data, pos + 3)
      width = read_u16_be(data, pos + 5)
    } else if marker == 0xC4 {
      // DHT
      let mut p = pos + 2
      let end_p = pos + seg_len
      while p < end_p {
        let tc_th = data[p].to_int()
        let tc = (tc_th >> 4) & 1
        let th = tc_th & 1
        p = p + 1
        let bits = FixedArray::make(16, 0)
        let mut total = 0
        for i = 0; i < 16; i = i + 1 {
          let b = data[p + i].to_int()
          bits[i] = b
          total = total + b
        }
        p = p + 16
        let vals = FixedArray::make(total, 0)
        for i = 0; i < total; i = i + 1 {
          vals[i] = data[p + i].to_int()
        }
        p = p + total
        let dec = build_huff_dec(bits, vals)
        if tc == 0 {
          dc_tables[th] = dec
        } else {
          ac_tables[th] = dec
        }
      }
    } else if marker == 0xDA {
      // SOS
      scan_start = pos + seg_len
      break
    }
    pos = pos + seg_len
  }

  let rgb = FixedArray::make(width * height * 3, 0)
  if width == 0 || height == 0 || scan_start == 0 {
    return { width, height, rgb }
  }

  let br = BitReader::new(data, scan_start)
  let mcu_w = (width + 15) / 16
  let mcu_h = (height + 15) / 16

  let qblock = FixedArray::make(64, 0)
  let work = FixedArray::make(64, 0)
  let y_blocks : FixedArray[FixedArray[Int]] = [
    FixedArray::make(64, 0),
    FixedArray::make(64, 0),
    FixedArray::make(64, 0),
    FixedArray::make(64, 0),
  ]
  let cb_block = FixedArray::make(64, 0)
  let cr_block = FixedArray::make(64, 0)

  let mut prev_dc_y = 0
  let mut prev_dc_cb = 0
  let mut prev_dc_cr = 0

  for my = 0; my < mcu_h; my = my + 1 {
    for mx = 0; mx < mcu_w; mx = mx + 1 {
      for b = 0; b < 4; b = b + 1 {
        prev_dc_y = decode_block(
          br, qtables[0], dc_tables[0], ac_tables[0], prev_dc_y, qblock, work, y_blocks[b]
        )
      }
      prev_dc_cb = decode_block(
        br, qtables[1], dc_tables[1], ac_tables[1], prev_dc_cb, qblock, work, cb_block
      )
      prev_dc_cr = decode_block(
        br, qtables[1], dc_tables[1], ac_tables[1], prev_dc_cr, qblock, work, cr_block
      )

      // Reconstruct 16x16 MCU RGB pixels with 4:2:0 upsampling
      let base_x = mx * 16
      let base_y = my * 16
      for py = 0; py < 16; py = py + 1 {
        let img_y = base_y + py
        if img_y >= height {
          continue
        }
        let yb_row = (py >> 3) * 2
        let y_in_row = py & 7
        let cy = py >> 1
        for px = 0; px < 16; px = px + 1 {
          let img_x = base_x + px
          if img_x >= width {
            continue
          }
          let yb = yb_row + (px >> 3)
          let y_val = y_blocks[yb][y_in_row * 8 + (px & 7)]
          let c_idx = cy * 8 + (px >> 1)
          let cb = cb_block[c_idx] - 128
          let cr = cr_block[c_idx] - 128

          let r = clamp_u8(y_val + ((359 * cr + 128) >> 8))
          let g = clamp_u8(y_val - ((88 * cb + 183 * cr + 128) >> 8))
          let b = clamp_u8(y_val + ((454 * cb + 128) >> 8))

          let out_idx = (img_y * width + img_x) * 3
          rgb[out_idx + 0] = r
          rgb[out_idx + 1] = g
          rgb[out_idx + 2] = b
        }
      }
    }
  }

  { width, height, rgb }
}
