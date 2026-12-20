/// ZFP 3D 4x4x4 orthogonal lifting transform, negabinary exponent alignment,
/// and embedded group-testing bitplane codec (Lindstrom, IEEE TVCG 2014).

const BLOCK_SIZE : Int = 64

/// 3D ZFP diagonal scan order sorting (x, y, z) by (x^2 + y^2 + z^2, x + y + z).
let perm_3d : FixedArray[Int] = [
  0, 1, 4, 16, 5, 17, 20, 2, 8, 32, 21, 6, 18, 9, 33, 36,
  10, 24, 34, 22, 12, 48, 37, 25, 38, 13, 49, 26, 7, 19, 28, 3,
  35, 14, 52, 39, 50, 11, 23, 40, 27, 42, 15, 53, 29, 56, 41, 51,
  30, 44, 54, 57, 43, 31, 58, 46, 45, 60, 55, 59, 61, 47, 62, 63,
]

pub struct BitWriter {
  bytes : FixedArray[Int]
  mut byte_pos : Int
  mut bit_buf : UInt
  mut bit_count : Int
  max_bits : Int
  mut written_bits : Int
}

pub fn BitWriter::new(cap_bytes : Int, max_bits : Int) -> BitWriter {
  {
    bytes: FixedArray::make(cap_bytes, 0),
    byte_pos: 0,
    bit_buf: 0U,
    bit_count: 0,
    max_bits,
    written_bits: 0,
  }
}

fn BitWriter::put_bit(self : BitWriter, bit : Int) -> Bool {
  if self.written_bits >= self.max_bits {
    return false
  }
  self.bit_buf = self.bit_buf | ((bit & 1).reinterpret_as_uint() << self.bit_count)
  self.bit_count = self.bit_count + 1
  self.written_bits = self.written_bits + 1
  if self.bit_count == 8 {
    self.bytes[self.byte_pos] = (self.bit_buf & 0xFFU).reinterpret_as_int()
    self.byte_pos = self.byte_pos + 1
    self.bit_buf = 0U
    self.bit_count = 0
  }
  true
}

fn BitWriter::put_bits(self : BitWriter, val : UInt, n : Int) -> Unit {
  for i = 0; i < n; i = i + 1 {
    if !self.put_bit(((val >> i) & 1U).reinterpret_as_int()) {
      break
    }
  }
}

fn BitWriter::flush(self : BitWriter) -> Int {
  if self.bit_count > 0 {
    self.bytes[self.byte_pos] = (self.bit_buf & 0xFFU).reinterpret_as_int()
    self.byte_pos = self.byte_pos + 1
    self.bit_buf = 0U
    self.bit_count = 0
  }
  self.byte_pos
}

pub struct BitReader {
  bytes : FixedArray[Int]
  mut byte_pos : Int
  mut bit_buf : UInt
  mut bit_count : Int
  max_bits : Int
  mut read_bits : Int
}

pub fn BitReader::new(bytes : FixedArray[Int], max_bits : Int) -> BitReader {
  {
    bytes,
    byte_pos: 0,
    bit_buf: 0U,
    bit_count: 0,
    max_bits,
    read_bits: 0,
  }
}

fn BitReader::get_bit(self : BitReader) -> (Int, Bool) {
  if self.read_bits >= self.max_bits {
    return (0, false)
  }
  if self.bit_count == 0 {
    if self.byte_pos >= self.bytes.length() {
      return (0, false)
    }
    self.bit_buf = self.bytes[self.byte_pos].reinterpret_as_uint() & 0xFFU
    self.byte_pos = self.byte_pos + 1
    self.bit_count = 8
  }
  let bit = (self.bit_buf & 1U).reinterpret_as_int()
  self.bit_buf = self.bit_buf >> 1
  self.bit_count = self.bit_count - 1
  self.read_bits = self.read_bits + 1
  (bit, true)
}

fn BitReader::get_bits(self : BitReader, n : Int) -> (UInt, Bool) {
  let mut acc = 0U
  for i = 0; i < n; i = i + 1 {
    let (b, ok) = self.get_bit()
    if !ok {
      return (acc, false)
    }
    acc = acc | (b.reinterpret_as_uint() << i)
  }
  (acc, true)
}

fn ldexp2_double(exp : Int) -> Double {
  let clamped = if exp < -1022 { -1022 } else if exp > 1023 { 1023 } else { exp }
  ((clamped + 1023).to_uint64() << 52).reinterpret_as_double()
}

fn double_exponent(v : Double) -> Int {
  let bits = v.reinterpret_as_uint64()
  let mag = bits & 0x7FFFFFFFFFFFFFFFUL
  if mag == 0UL {
    return -10000
  }
  (((mag >> 52) & 0x7FFUL).to_int()) - 1023
}

/// Forward 1D 4-point orthogonal ZFP lifting transform along stride `s`.
fn fwd_lift_1d(p : FixedArray[Int], off : Int, s : Int) -> Unit {
  let mut x = p[off]
  let mut y = p[off + s]
  let mut z = p[off + 2 * s]
  let mut w = p[off + 3 * s]

  x = x + w
  x = x >> 1
  w = w - x
  z = z + y
  z = z >> 1
  y = y - z
  x = x + z
  x = x >> 1
  z = z - x
  w = w + y
  w = w >> 1
  y = y - w
  w = w + (y >> 1)
  y = y - (w >> 1)

  p[off] = x
  p[off + s] = y
  p[off + 2 * s] = z
  p[off + 3 * s] = w
}

/// Inverse 1D 4-point orthogonal ZFP lifting transform along stride `s`.
fn inv_lift_1d(p : FixedArray[Int], off : Int, s : Int) -> Unit {
  let mut x = p[off]
  let mut y = p[off + s]
  let mut z = p[off + 2 * s]
  let mut w = p[off + 3 * s]

  y = y + (w >> 1)
  w = w - (y >> 1)
  y = y + w
  w = w << 1
  w = w - y
  z = z + x
  x = x << 1
  x = x - z
  y = y + z
  z = z << 1
  z = z - y
  w = w + x
  x = x << 1
  x = x - w

  p[off] = x
  p[off + s] = y
  p[off + 2 * s] = z
  p[off + 3 * s] = w
}

fn fwd_xform_3d(iblock : FixedArray[Int]) -> Unit {
  // Z axis (stride 16)
  for y = 0; y < 4; y = y + 1 {
    for x = 0; x < 4; x = x + 1 {
      fwd_lift_1d(iblock, x + 4 * y, 16)
    }
  }
  // Y axis (stride 4)
  for z = 0; z < 4; z = z + 1 {
    for x = 0; x < 4; x = x + 1 {
      fwd_lift_1d(iblock, x + 16 * z, 4)
    }
  }
  // X axis (stride 1)
  for z = 0; z < 4; z = z + 1 {
    for y = 0; y < 4; y = y + 1 {
      fwd_lift_1d(iblock, 4 * y + 16 * z, 1)
    }
  }
}

fn inv_xform_3d(iblock : FixedArray[Int]) -> Unit {
  // X axis (stride 1)
  for z = 0; z < 4; z = z + 1 {
    for y = 0; y < 4; y = y + 1 {
      inv_lift_1d(iblock, 4 * y + 16 * z, 1)
    }
  }
  // Y axis (stride 4)
  for z = 0; z < 4; z = z + 1 {
    for x = 0; x < 4; x = x + 1 {
      inv_lift_1d(iblock, x + 16 * z, 4)
    }
  }
  // Z axis (stride 16)
  for y = 0; y < 4; y = y + 1 {
    for x = 0; x < 4; x = x + 1 {
      inv_lift_1d(iblock, x + 4 * y, 16)
    }
  }
}

fn int_to_negabinary(x : Int) -> UInt {
  (x.reinterpret_as_uint() + 0xAAAAAAAAU) ^ 0xAAAAAAAAU
}

fn negabinary_to_int(u : UInt) -> Int {
  ((u ^ 0xAAAAAAAAU) - 0xAAAAAAAAU).reinterpret_as_int()
}

pub fn zfp_encode_block(fblock : FixedArray[Double], max_bits : Int) -> (FixedArray[Int], Int, Int) {
  let writer = BitWriter::new((max_bits + 7) / 8 + 8, max_bits)

  // 1. Find maximum block exponent
  let mut emax = -10000
  for i = 0; i < BLOCK_SIZE; i = i + 1 {
    let e = double_exponent(fblock[i])
    if e > emax {
      emax = e
    }
  }

  if emax < -126 {
    // All-zero block marker: single 0 bit
    ignore(writer.put_bit(0))
    let used = writer.flush()
    return (writer.bytes, used, writer.written_bits)
  }

  // Emit non-zero flag + 8-bit biased exponent (bias 127)
  let e_biased = emax + 127
  let e_clamped = if e_biased < 1 { 1 } else if e_biased > 254 { 254 } else { e_biased }
  ignore(writer.put_bit(1))
  writer.put_bits(e_clamped.reinterpret_as_uint(), 8)

  // 2. Align & quantize into 30-bit signed fixed-point integers
  let scale = ldexp2_double(29 - (e_clamped - 127))
  let iblock = FixedArray::make(BLOCK_SIZE, 0)
  for i = 0; i < BLOCK_SIZE; i = i + 1 {
    let scaled = fblock[i] * scale
    let rounded = if scaled >= 0.0 { scaled + 0.5 } else { scaled - 0.5 }
    iblock[i] = rounded.to_int()
  }

  // 3. Forward 3D orthogonal lifting transform
  fwd_xform_3d(iblock)

  // 4. Diagonal reordering + negabinary conversion
  let ublock = FixedArray::make(BLOCK_SIZE, 0U)
  for i = 0; i < BLOCK_SIZE; i = i + 1 {
    ublock[i] = int_to_negabinary(iblock[perm_3d[i]])
  }

  // 5. Embedded group-testing bitplane encoding (MSB=31 down to LSB=0)
  let mut m = 0
  let mut k = 31
  while k >= 0 && writer.written_bits < max_bits {
    // Emit bit k of all currently significant coefficients [0 .. m-1]
    for i = 0; i < m; i = i + 1 {
      let b = ((ublock[i] >> k) & 1U).reinterpret_as_int()
      if !writer.put_bit(b) {
        break
      }
    }
    if writer.written_bits >= max_bits {
      break
    }

    // Group-test remaining coefficients [m .. 63]
    let mut j = m
    while j < BLOCK_SIZE && writer.written_bits < max_bits {
      let mut any_one = false
      for t = j; t < BLOCK_SIZE; t = t + 1 {
        if ((ublock[t] >> k) & 1U) != 0U {
          any_one = true
          break
        }
      }
      if !any_one {
        ignore(writer.put_bit(0))
        break
      }
      if !writer.put_bit(1) {
        break
      }
      // Emit bits from j until we encounter the next 1-bit
      while j < BLOCK_SIZE && writer.written_bits < max_bits {
        let b = ((ublock[j] >> k) & 1U).reinterpret_as_int()
        if !writer.put_bit(b) {
          j = BLOCK_SIZE
          break
        }
        j = j + 1
        if b == 1 {
          m = j
          break
        }
      }
    }
    k = k - 1
  }

  let used = writer.flush()
  (writer.bytes, used, writer.written_bits)
}

pub fn zfp_decode_block(encoded : FixedArray[Int], max_bits : Int, out_fblock : FixedArray[Double]) -> Bool {
  let reader = BitReader::new(encoded, max_bits)
  let (non_zero, ok0) = reader.get_bit()
  if !ok0 {
    return false
  }
  if non_zero == 0 {
    for i = 0; i < BLOCK_SIZE; i = i + 1 {
      out_fblock[i] = 0.0
    }
    return true
  }

  let (eb_raw, ok1) = reader.get_bits(8)
  if !ok1 {
    return false
  }
  let emax = eb_raw.reinterpret_as_int() - 127

  let ublock = FixedArray::make(BLOCK_SIZE, 0U)
  let mut m = 0
  let mut k = 31
  while k >= 0 && reader.read_bits < max_bits {
    for i = 0; i < m; i = i + 1 {
      let (b, ok) = reader.get_bit()
      if !ok {
        break
      }
      if b == 1 {
        ublock[i] = ublock[i] | (1U << k)
      }
    }
    if reader.read_bits >= max_bits {
      break
    }

    let mut j = m
    while j < BLOCK_SIZE && reader.read_bits < max_bits {
      let (grp, ok_g) = reader.get_bit()
      if !ok_g || grp == 0 {
        break
      }
      while j < BLOCK_SIZE && reader.read_bits < max_bits {
        let (b, ok_b) = reader.get_bit()
        if !ok_b {
          j = BLOCK_SIZE
          break
        }
        if b == 1 {
          ublock[j] = ublock[j] | (1U << k)
          j = j + 1
          m = j
          break
        }
        j = j + 1
      }
    }
    k = k - 1
  }

  // Inverse negabinary + inverse permutation
  let iblock = FixedArray::make(BLOCK_SIZE, 0)
  for i = 0; i < BLOCK_SIZE; i = i + 1 {
    iblock[perm_3d[i]] = negabinary_to_int(ublock[i])
  }

  // Inverse 3D orthogonal lifting transform
  inv_xform_3d(iblock)

  let inv_scale = ldexp2_double((emax - 29))
  for i = 0; i < BLOCK_SIZE; i = i + 1 {
    out_fblock[i] = iblock[i].to_double() * inv_scale
  }
  true
}
