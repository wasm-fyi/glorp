/// Elias Omega universal prefix-free integer codec with backwards stack
/// construction, sign-extension ZigZag delta coding, and multi-value decoding.

fn clz64(x : UInt64) -> Int {
  if x == 0UL {
    return 64
  }
  let mut n = 0
  let mut v = x
  if (v & 0xFFFFFFFF00000000UL) == 0UL {
    n = n + 32
    v = v << 32
  }
  if (v & 0xFFFF000000000000UL) == 0UL {
    n = n + 16
    v = v << 16
  }
  if (v & 0xFF00000000000000UL) == 0UL {
    n = n + 8
    v = v << 8
  }
  if (v & 0xF000000000000000UL) == 0UL {
    n = n + 4
    v = v << 4
  }
  if (v & 0xC000000000000000UL) == 0UL {
    n = n + 2
    v = v << 2
  }
  if (v & 0x8000000000000000UL) == 0UL {
    n = n + 1
  }
  n
}

pub fn bit_len_u64(x : UInt64) -> Int {
  if x == 0UL {
    0
  } else {
    64 - clz64(x)
  }
}

pub fn sign_extend_i64(val : UInt64, bits : Int) -> Int64 {
  if bits <= 0 || bits >= 64 {
    return val.reinterpret_as_int64()
  }
  let shift = 64 - bits
  (val.reinterpret_as_int64() << shift) >> shift
}

pub fn zigzag_pos_encode(v : Int64) -> UInt64 {
  let sign = (v >> 63).reinterpret_as_uint64()
  let zz = ((v.reinterpret_as_uint64() << 1) ^ sign)
  zz + 1UL
}

pub fn zigzag_pos_decode(p : UInt64) -> Int64 {
  let zz = p - 1UL
  let shifted = (zz >> 1).reinterpret_as_int64()
  let neg = -((zz & 1UL).reinterpret_as_int64())
  shifted ^ neg
}

pub struct OmegaWriter {
  bytes : Array[Byte]
  mut cur_byte : UInt
  mut bits_in_byte : Int
  mut total_bits : Int
  stack : FixedArray[UInt]
}

pub fn OmegaWriter::new() -> OmegaWriter {
  {
    bytes: [],
    cur_byte: 0U,
    bits_in_byte: 0,
    total_bits: 0,
    stack: FixedArray::make(128, 0U),
  }
}

fn OmegaWriter::push_bit(self : OmegaWriter, b : UInt) -> Unit {
  self.cur_byte = (self.cur_byte << 1) | (b & 1U)
  self.bits_in_byte = self.bits_in_byte + 1
  self.total_bits = self.total_bits + 1
  if self.bits_in_byte == 8 {
    self.bytes.push(self.cur_byte.to_byte())
    self.cur_byte = 0U
    self.bits_in_byte = 0
  }
}

/// Encode positive integer `n >= 1` using backwards bit-construction stack.
pub fn OmegaWriter::write_omega(self : OmegaWriter, n : UInt64) -> Unit {
  let mut sp = 0
  self.stack[sp] = 0U
  sp = sp + 1

  let mut cur = n
  while cur > 1UL {
    let len = bit_len_u64(cur)
    for k = 0; k < len; k = k + 1 {
      self.stack[sp] = ((cur >> k) & 1UL).to_uint()
      sp = sp + 1
    }
    cur = (len - 1).to_uint64()
  }

  while sp > 0 {
    sp = sp - 1
    self.push_bit(self.stack[sp])
  }
}

pub fn OmegaWriter::finish(self : OmegaWriter) -> (Array[Byte], Int) {
  if self.bits_in_byte > 0 {
    let padded = self.cur_byte << (8 - self.bits_in_byte)
    self.bytes.push(padded.to_byte())
    self.cur_byte = 0U
    self.bits_in_byte = 0
  }
  (self.bytes, self.total_bits)
}

pub struct OmegaReader {
  bytes : Array[Byte]
  mut byte_pos : Int
  mut bit_pos : Int
}

pub fn OmegaReader::new(bytes : Array[Byte]) -> OmegaReader {
  { bytes, byte_pos: 0, bit_pos: 0 }
}

fn OmegaReader::read_bit(self : OmegaReader) -> UInt64 {
  let b = self.bytes[self.byte_pos].to_uint64()
  let bit = (b >> (7 - self.bit_pos)) & 1UL
  self.bit_pos = self.bit_pos + 1
  if self.bit_pos == 8 {
    self.bit_pos = 0
    self.byte_pos = self.byte_pos + 1
  }
  bit
}

fn OmegaReader::read_bits(self : OmegaReader, count : Int) -> UInt64 {
  let mut acc = 0UL
  let mut rem = count
  while rem > 0 {
    let avail = 8 - self.bit_pos
    let take = if rem < avail { rem } else { avail }
    let b = self.bytes[self.byte_pos].to_uint64()
    let shift = avail - take
    let mask = (1UL << take) - 1UL
    acc = (acc << take) | ((b >> shift) & mask)
    self.bit_pos = self.bit_pos + take
    if self.bit_pos == 8 {
      self.bit_pos = 0
      self.byte_pos = self.byte_pos + 1
    }
    rem = rem - take
  }
  acc
}

/// Prefix-free Elias Omega decoder returning (decoded_value, bits_consumed).
pub fn OmegaReader::read_omega(self : OmegaReader) -> (UInt64, Int) {
  let mut n = 1UL
  let mut bits_used = 0
  while true {
    let lead = self.read_bit()
    bits_used = bits_used + 1
    if lead == 0UL {
      break
    }
    let width = n.to_int()
    let tail = self.read_bits(width)
    bits_used = bits_used + width
    n = (1UL << width) | tail
  }
  (n, bits_used)
}
