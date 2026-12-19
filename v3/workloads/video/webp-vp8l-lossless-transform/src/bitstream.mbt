///|
/// VP8L LSB-first bitstream reader and writer backed by moonbitlang/core/buffer.
pub struct BitReader {
  data : Bytes
  mut byte_pos : Int
  mut bit_buf : UInt64
  mut bit_count : Int
}

///|
pub fn BitReader::new(data : Bytes) -> BitReader {
  { data, byte_pos: 0, bit_buf: 0UL, bit_count: 0 }
}

///|
fn BitReader::fill(self : BitReader, n : Int) -> Unit {
  while self.bit_count < n && self.byte_pos < self.data.length() {
    let b = self.data[self.byte_pos].to_int().to_uint64()
    self.bit_buf = self.bit_buf | (b << self.bit_count)
    self.byte_pos = self.byte_pos + 1
    self.bit_count = self.bit_count + 8
  }
}

///|
pub fn BitReader::peek_bits(self : BitReader, n : Int) -> Int {
  self.fill(n)
  let mask = (1UL << n) - 1UL
  (self.bit_buf & mask).to_int()
}

///|
pub fn BitReader::drop_bits(self : BitReader, n : Int) -> Unit {
  self.bit_buf = self.bit_buf >> n
  self.bit_count = self.bit_count - n
}

///|
pub fn BitReader::read_bits(self : BitReader, n : Int) -> Int {
  if n == 0 {
    return 0
  }
  self.fill(n)
  let mask = (1UL << n) - 1UL
  let v = (self.bit_buf & mask).to_int()
  self.bit_buf = self.bit_buf >> n
  self.bit_count = self.bit_count - n
  v
}

///|
pub struct BitWriter {
  buf : @buffer.Buffer
  mut bit_buf : UInt64
  mut bit_count : Int
}

///|
pub fn BitWriter::new() -> BitWriter {
  { buf: @buffer.new(size_hint=4096), bit_buf: 0UL, bit_count: 0 }
}

///|
pub fn BitWriter::write_bits(self : BitWriter, val : Int, n : Int) -> Unit {
  if n == 0 {
    return
  }
  let mask = (1UL << n) - 1UL
  let v = val.to_uint64() & mask
  self.bit_buf = self.bit_buf | (v << self.bit_count)
  self.bit_count = self.bit_count + n
  while self.bit_count >= 8 {
    self.buf.write_byte((self.bit_buf & 255UL).to_byte())
    self.bit_buf = self.bit_buf >> 8
    self.bit_count = self.bit_count - 8
  }
}

///|
pub fn BitWriter::finish(self : BitWriter) -> Bytes {
  if self.bit_count > 0 {
    self.buf.write_byte((self.bit_buf & 255UL).to_byte())
    self.bit_buf = 0UL
    self.bit_count = 0
  }
  self.buf.to_bytes()
}
