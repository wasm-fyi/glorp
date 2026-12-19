// LZX 16-bit little-endian word bitstream reader & writer.
// Per Microsoft CAB LZX specification, bits are packed MSB-first within 16-bit LE words.

priv struct LzxBitReader {
  buf : FixedArray[Byte]
  len : Int
  mut byte_pos : Int
  mut bit_buf : UInt64
  mut bits_left : Int
}

fn LzxBitReader::new(buf : FixedArray[Byte], len : Int) -> LzxBitReader {
  { buf, len, byte_pos: 0, bit_buf: 0UL, bits_left: 0 }
}

fn LzxBitReader::ensure_bits(self : LzxBitReader, n : Int) -> Unit {
  while self.bits_left < n {
    let lo = if self.byte_pos < self.len {
      self.buf[self.byte_pos].to_uint64()
    } else {
      0UL
    }
    let hi = if self.byte_pos + 1 < self.len {
      self.buf[self.byte_pos + 1].to_uint64()
    } else {
      0UL
    }
    self.byte_pos = self.byte_pos + 2
    let word = lo | (hi << 8)
    self.bit_buf = self.bit_buf | (word << (48 - self.bits_left))
    self.bits_left = self.bits_left + 16
  }
}

fn LzxBitReader::peek_bits(self : LzxBitReader, n : Int) -> Int {
  if n == 0 {
    return 0
  }
  self.ensure_bits(n)
  (self.bit_buf >> (64 - n)).to_int()
}

fn LzxBitReader::remove_bits(self : LzxBitReader, n : Int) -> Unit {
  if n > 0 {
    self.bit_buf = self.bit_buf << n
    self.bits_left = self.bits_left - n
  }
}

fn LzxBitReader::read_bits(self : LzxBitReader, n : Int) -> Int {
  if n == 0 {
    return 0
  }
  let v = self.peek_bits(n)
  self.remove_bits(n)
  v
}

fn LzxBitReader::align_to_16(self : LzxBitReader) -> Unit {
  let rem = self.bits_left % 16
  if rem > 0 {
    self.remove_bits(rem)
  }
  while self.bits_left >= 16 {
    self.bits_left = self.bits_left - 16
    self.byte_pos = self.byte_pos - 2
  }
  self.bit_buf = 0UL
}

fn LzxBitReader::read_u32_le_aligned(self : LzxBitReader) -> Int {
  let b0 = self.buf[self.byte_pos].to_int()
  let b1 = self.buf[self.byte_pos + 1].to_int()
  let b2 = self.buf[self.byte_pos + 2].to_int()
  let b3 = self.buf[self.byte_pos + 3].to_int()
  self.byte_pos = self.byte_pos + 4
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

fn LzxBitReader::read_raw_byte_aligned(self : LzxBitReader) -> Byte {
  let b = self.buf[self.byte_pos]
  self.byte_pos = self.byte_pos + 1
  b
}

priv struct LzxBitWriter {
  buf : FixedArray[Byte]
  mut byte_pos : Int
  mut bit_buf : UInt64
  mut bits_used : Int
}

fn LzxBitWriter::new(buf : FixedArray[Byte]) -> LzxBitWriter {
  { buf, byte_pos: 0, bit_buf: 0UL, bits_used: 0 }
}

fn LzxBitWriter::write_bits(self : LzxBitWriter, bits : Int, n : Int) -> Unit {
  if n == 0 {
    return
  }
  let mask = (1UL << n) - 1UL
  let v = bits.reinterpret_as_uint().to_uint64() & mask
  self.bit_buf = self.bit_buf | (v << (64 - self.bits_used - n))
  self.bits_used = self.bits_used + n
  while self.bits_used >= 16 {
    let word = (self.bit_buf >> 48) & 0xFFFFUL
    self.buf[self.byte_pos] = (word & 0xFFUL).to_byte()
    self.buf[self.byte_pos + 1] = ((word >> 8) & 0xFFUL).to_byte()
    self.byte_pos = self.byte_pos + 2
    self.bit_buf = self.bit_buf << 16
    self.bits_used = self.bits_used - 16
  }
}

fn LzxBitWriter::align_to_16(self : LzxBitWriter) -> Unit {
  if self.bits_used > 0 {
    let word = (self.bit_buf >> 48) & 0xFFFFUL
    self.buf[self.byte_pos] = (word & 0xFFUL).to_byte()
    self.buf[self.byte_pos + 1] = ((word >> 8) & 0xFFUL).to_byte()
    self.byte_pos = self.byte_pos + 2
    self.bit_buf = 0UL
    self.bits_used = 0
  }
}

fn LzxBitWriter::write_u32_le_aligned(self : LzxBitWriter, v : Int) -> Unit {
  self.buf[self.byte_pos] = (v & 0xFF).to_byte()
  self.buf[self.byte_pos + 1] = ((v >> 8) & 0xFF).to_byte()
  self.buf[self.byte_pos + 2] = ((v >> 16) & 0xFF).to_byte()
  self.buf[self.byte_pos + 3] = ((v >> 24) & 0xFF).to_byte()
  self.byte_pos = self.byte_pos + 4
}

fn LzxBitWriter::write_raw_byte_aligned(self : LzxBitWriter, b : Byte) -> Unit {
  self.buf[self.byte_pos] = b
  self.byte_pos = self.byte_pos + 1
}
