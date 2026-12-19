///| Version 2-M (25x25) QR Code matrix encoder/decoder (44 codewords: 28 data + 16 RS ECC)
pub let qr_size : Int = 25

///|
pub struct QrMatrix {
  modules : FixedArray[Int] // 0 = light, 1 = dark
  is_func : FixedArray[Bool]
}

///|
pub fn QrMatrix::new() -> QrMatrix {
  {
    modules: FixedArray::make(qr_size * qr_size, 0),
    is_func: FixedArray::make(qr_size * qr_size, false),
  }
}

///|
fn QrMatrix::set_func(self : QrMatrix, r : Int, c : Int, dark : Bool) -> Unit {
  if r >= 0 && r < qr_size && c >= 0 && c < qr_size {
    self.modules[r * qr_size + c] = if dark { 1 } else { 0 }
    self.is_func[r * qr_size + c] = true
  }
}

///|
fn draw_finder(m : QrMatrix, r0 : Int, c0 : Int) -> Unit {
  for dr = -1; dr <= 7; dr = dr + 1 {
    for dc = -1; dc <= 7; dc = dc + 1 {
      let r = r0 + dr
      let c = c0 + dc
      if r >= 0 && r < qr_size && c >= 0 && c < qr_size {
        let in_box = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6
        let dark = if !in_box {
          false
        } else {
          dr == 0 ||
          dr == 6 ||
          dc == 0 ||
          dc == 6 ||
          (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4)
        }
        m.set_func(r, c, dark)
      }
    }
  }
}

///|
fn draw_alignment(m : QrMatrix, cr : Int, cc : Int) -> Unit {
  for dr = -2; dr <= 2; dr = dr + 1 {
    for dc = -2; dc <= 2; dc = dc + 1 {
      let dark = dr == -2 ||
        dr == 2 ||
        dc == -2 ||
        dc == 2 ||
        (dr == 0 && dc == 0)
      m.set_func(cr + dr, cc + dc, dark)
    }
  }
}

///|
fn draw_function_patterns(m : QrMatrix) -> Unit {
  draw_finder(m, 0, 0)
  draw_finder(m, 0, qr_size - 7)
  draw_finder(m, qr_size - 7, 0)
  draw_alignment(m, 18, 18)

  // Timing patterns at row 6 and col 6
  for i = 8; i < qr_size - 8; i = i + 1 {
    let dark = (i & 1) == 0
    m.set_func(6, i, dark)
    m.set_func(i, 6, dark)
  }

  // Dark module (4*V + 9, 8) = (17, 8)
  m.set_func(17, 8, true)

  // Reserve format info bits (set to light initially)
  for i = 0; i < 9; i = i + 1 {
    if i != 6 {
      m.set_func(8, i, false)
      m.set_func(i, 8, false)
    }
  }
  for i = 0; i < 8; i = i + 1 {
    m.set_func(8, qr_size - 1 - i, false)
    if i < 7 {
      m.set_func(qr_size - 1 - i, 8, false)
    }
  }
}

///|
fn bch_format_bits(ecc_bits : Int, mask : Int) -> Int {
  let data = (ecc_bits << 3) | mask
  let mut rem = data << 10
  for i = 4; i >= 0; i = i - 1 {
    if (rem & (1 << (i + 10))) != 0 {
      rem = rem ^ (0x537 << i)
    }
  }
  ((data << 10) | rem) ^ 0x5412
}

///|
fn write_format_bits(m : QrMatrix, fmt : Int) -> Unit {
  // Primary copy around top-left finder
  let tl_coords : Array[(Int, Int)] = [
    (8, 0), (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 7), (8, 8),
    (7, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8), (0, 8),
  ]
  for k = 0; k < 15; k = k + 1 {
    let bit = ((fmt >> (14 - k)) & 1) == 1
    let (r, c) = tl_coords[k]
    m.modules[r * qr_size + c] = if bit { 1 } else { 0 }
  }
  // Secondary copy split across bottom-left (bits 14..8) and top-right (bits 7..0)
  for k = 0; k < 7; k = k + 1 {
    let bit = ((fmt >> (14 - k)) & 1) == 1
    m.modules[(qr_size - 1 - k) * qr_size + 8] = if bit { 1 } else { 0 }
  }
  for k = 0; k < 8; k = k + 1 {
    let bit = ((fmt >> (7 - k)) & 1) == 1
    m.modules[8 * qr_size + (qr_size - 8 + k)] = if bit { 1 } else { 0 }
  }
}

///|
fn mask_bit(mask : Int, r : Int, c : Int) -> Bool {
  match mask {
    0 => ((r + c) & 1) == 0
    1 => (r & 1) == 0
    2 => c % 3 == 0
    3 => (r + c) % 3 == 0
    4 => ((r / 2 + c / 3) & 1) == 0
    5 => (r * c) % 2 + (r * c) % 3 == 0
    6 => (((r * c) % 2 + (r * c) % 3) & 1) == 0
    _ => (((r + c) % 2 + (r * c) % 3) & 1) == 0
  }
}

///| Encode ASCII/byte message into Version 2-M QR code (max 26 payload bytes)
pub fn encode_qr_v2m(gf : Gf256, payload : Bytes) -> QrMatrix {
  // Byte mode: 4-bit mode (0100), 8-bit count, payload bytes, 4-bit terminator, pad to 28 bytes
  let data = Array::make(28, 0)
  let bit_buf : Array[Int] = []
  fn push_bits(val : Int, nbits : Int) {
    for i = nbits - 1; i >= 0; i = i - 1 {
      bit_buf.push((val >> i) & 1)
    }
  }

  push_bits(0b0100, 4)
  push_bits(payload.length(), 8)
  for i = 0; i < payload.length(); i = i + 1 {
    push_bits(payload[i].to_int(), 8)
  }
  push_bits(0, 4)
  while bit_buf.length() % 8 != 0 {
    bit_buf.push(0)
  }
  let n_bytes = bit_buf.length() / 8
  for i = 0; i < n_bytes && i < 28; i = i + 1 {
    let mut b = 0
    for k = 0; k < 8; k = k + 1 {
      b = (b << 1) | bit_buf[i * 8 + k]
    }
    data[i] = b
  }
  let pads = [0xEC, 0x11]
  for i = n_bytes; i < 28; i = i + 1 {
    data[i] = pads[(i - n_bytes) & 1]
  }

  let codewords = rs_encode(gf, data, 16) // 44 codewords total
  let m = QrMatrix::new()
  draw_function_patterns(m)

  // Place 352 codeword bits in standard zigzag scan
  let mut bit_idx = 0
  let mut upward = true
  let mut col = qr_size - 1
  while col > 0 {
    if col == 6 {
      col = col - 1
    }
    for step = 0; step < qr_size; step = step + 1 {
      let row = if upward { qr_size - 1 - step } else { step }
      for dc = 0; dc < 2; dc = dc + 1 {
        let c = col - dc
        if !m.is_func[row * qr_size + c] {
          let mut bit = 0
          if bit_idx < codewords.length() * 8 {
            let cw = codewords[bit_idx >> 3]
            bit = (cw >> (7 - (bit_idx & 7))) & 1
            bit_idx = bit_idx + 1
          }
          m.modules[row * qr_size + c] = bit
        }
      }
    }
    upward = !upward
    col = col - 2
  }

  // Apply mask 2 (or mask 0) cleanly & write format info (ECC M = 0b00)
  let chosen_mask = 2
  for r = 0; r < qr_size; r = r + 1 {
    for c = 0; c < qr_size; c = c + 1 {
      if !m.is_func[r * qr_size + c] && mask_bit(chosen_mask, r, c) {
        m.modules[r * qr_size + c] = m.modules[r * qr_size + c] ^ 1
      }
    }
  }
  write_format_bits(m, bch_format_bits(0b00, chosen_mask))
  m
}

///| Read format info, unmask data modules, and decode payload via GF(256) RS
pub fn decode_qr_v2m(gf : Gf256, raw_bits : FixedArray[Int]) -> (Bytes, Int) {
  let m = QrMatrix::new()
  draw_function_patterns(m)

  // Read primary 15-bit format word
  let tl_coords : Array[(Int, Int)] = [
    (8, 0), (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 7), (8, 8),
    (7, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8), (0, 8),
  ]
  let mut fmt_raw = 0
  for k = 0; k < 15; k = k + 1 {
    let (r, c) = tl_coords[k]
    fmt_raw = (fmt_raw << 1) | (raw_bits[r * qr_size + c] & 1)
  }

  // Nearest-Hamming-distance BCH(15,5) format match across all 32 valid format words
  let mut best_mask = 0
  let mut best_dist = 100
  for ecc = 0; ecc < 4; ecc = ecc + 1 {
    for mask = 0; mask < 8; mask = mask + 1 {
      let cand = bch_format_bits(ecc, mask)
      let mut diff = cand ^ fmt_raw
      let mut dist = 0
      while diff != 0 {
        dist = dist + (diff & 1)
        diff = diff >> 1
      }
      if dist < best_dist {
        best_dist = dist
        best_mask = mask
      }
    }
  }

  // Extract 44 codewords with unmasking
  let codewords = Array::make(44, 0)
  let mut bit_idx = 0
  let mut upward = true
  let mut col = qr_size - 1
  while col > 0 {
    if col == 6 {
      col = col - 1
    }
    for step = 0; step < qr_size; step = step + 1 {
      let row = if upward { qr_size - 1 - step } else { step }
      for dc = 0; dc < 2; dc = dc + 1 {
        let c = col - dc
        if !m.is_func[row * qr_size + c] && bit_idx < 44 * 8 {
          let mut bit = raw_bits[row * qr_size + c] & 1
          if mask_bit(best_mask, row, c) {
            bit = bit ^ 1
          }
          let cw_idx = bit_idx >> 3
          codewords[cw_idx] = (codewords[cw_idx] << 1) | bit
          bit_idx = bit_idx + 1
        }
      }
    }
    upward = !upward
    col = col - 2
  }

  let (corrected, n_errs) = rs_decode(gf, codewords, 16)
  if n_errs < 0 {
    return (b"", -1)
  }

  // Unpack byte-mode payload (4-bit mode, 8-bit len, bytes)
  let count = ((corrected[0] & 0x0F) << 4) | ((corrected[1] >> 4) & 0x0F)
  let safe_count = if count > 26 { 26 } else { count }
  let out = FixedArray::make(safe_count, b'\x00')
  for i = 0; i < safe_count; i = i + 1 {
    let val = ((corrected[i + 1] & 0x0F) << 4) | ((corrected[i + 2] >> 4) & 0x0F)
    out[i] = val.to_byte()
  }
  (Bytes::from_array(out), n_errs)
}
