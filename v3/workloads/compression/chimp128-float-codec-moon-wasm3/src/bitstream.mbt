/// Bit-level MSB-first writer and reader for Chimp128 flag and payload streams.

pub struct BitWriter {
  bytes : Array[Byte]
  mut cur_byte : UInt
  mut bits_in_byte : Int
  mut total_bits : Int
}

pub fn BitWriter::new() -> BitWriter {
  { bytes: [], cur_byte: 0U, bits_in_byte: 0, total_bits: 0 }
}

pub fn BitWriter::write_bits(self : BitWriter, val : UInt64, num_bits : Int) -> Unit {
  if num_bits <= 0 {
    return
  }
  let mut rem = num_bits
  while rem > 0 {
    let space = 8 - self.bits_in_byte
    let take = if rem < space { rem } else { space }
    let shift = rem - take
    let mask = (1UL << take) - 1UL
    let chunk = ((val >> shift) & mask).to_uint()
    self.cur_byte = (self.cur_byte << take) | chunk
    self.bits_in_byte = self.bits_in_byte + take
    self.total_bits = self.total_bits + take
    rem = rem - take
    if self.bits_in_byte == 8 {
      self.bytes.push(self.cur_byte.to_byte())
      self.cur_byte = 0U
      self.bits_in_byte = 0
    }
  }
}

pub fn BitWriter::finish(self : BitWriter) -> (Array[Byte], Int) {
  if self.bits_in_byte > 0 {
    let padded = self.cur_byte << (8 - self.bits_in_byte)
    self.bytes.push(padded.to_byte())
    self.cur_byte = 0U
    self.bits_in_byte = 0
  }
  (self.bytes, self.total_bits)
}

pub struct BitReader {
  bytes : Array[Byte]
  mut byte_pos : Int
  mut bit_pos : Int
}

pub fn BitReader::new(bytes : Array[Byte]) -> BitReader {
  { bytes, byte_pos: 0, bit_pos: 0 }
}

pub fn BitReader::read_bits(self : BitReader, num_bits : Int) -> UInt64 {
  if num_bits <= 0 {
    return 0UL
  }
  let mut out = 0UL
  let mut rem = num_bits
  while rem > 0 {
    let avail = 8 - self.bit_pos
    let take = if rem < avail { rem } else { avail }
    let b = self.bytes[self.byte_pos].to_uint64()
    let shift = avail - take
    let mask = (1UL << take) - 1UL
    let chunk = (b >> shift) & mask
    out = (out << take) | chunk
    self.bit_pos = self.bit_pos + take
    if self.bit_pos == 8 {
      self.bit_pos = 0
      self.byte_pos = self.byte_pos + 1
    }
    rem = rem - take
  }
  out
}
