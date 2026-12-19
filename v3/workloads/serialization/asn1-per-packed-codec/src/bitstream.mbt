///|
pub suberror PerError {
  UnexpectedEof
  InvalidValue(String)
  SchemaMismatch(String)
}

///|
/// MSB-first bit-aligned UPER writer backed by @buffer.Buffer.
pub struct BitWriter {
  buf : @buffer.Buffer
  mut cur_byte : Int
  mut bit_pos : Int // 0..7 bits currently filled in cur_byte (MSB first)
  mut total_bits : Int
}

///|
pub fn BitWriter::new() -> BitWriter {
  { buf: @buffer.new(), cur_byte: 0, bit_pos: 0, total_bits: 0 }
}

///|
pub fn BitWriter::write_bit(self : BitWriter, bit : Int) -> Unit {
  if (bit & 1) != 0 {
    self.cur_byte = self.cur_byte | (1 << (7 - self.bit_pos))
  }
  self.bit_pos += 1
  self.total_bits += 1
  if self.bit_pos == 8 {
    self.buf.write_byte(self.cur_byte.to_byte())
    self.cur_byte = 0
    self.bit_pos = 0
  }
}

///|
pub fn BitWriter::write_bits_u64(
  self : BitWriter,
  val : UInt64,
  nbits : Int,
) -> Unit {
  for i = nbits - 1; i >= 0; i = i - 1 {
    let b = ((val >> i) & 1UL).to_int()
    self.write_bit(b)
  }
}

///|
pub fn BitWriter::write_bits_bigint(
  self : BitWriter,
  val : @bigint.BigInt,
  nbits : Int,
) -> Unit {
  let zero = @bigint.BigInt::from_int(0)
  let one = @bigint.BigInt::from_int(1)
  for i = nbits - 1; i >= 0; i = i - 1 {
    let bit_val = (val >> i) & one
    self.write_bit(if bit_val != zero { 1 } else { 0 })
  }
}

///|
pub fn BitWriter::write_byte_unaligned(self : BitWriter, b : Byte) -> Unit {
  self.write_bits_u64(b.to_int().to_uint64(), 8)
}

///|
pub fn BitWriter::write_bytes_unaligned(
  self : BitWriter,
  data : Bytes,
) -> Unit {
  for i = 0; i < data.length(); i = i + 1 {
    self.write_byte_unaligned(data[i])
  }
}

///|
pub fn BitWriter::write_bit_string_unaligned(
  self : BitWriter,
  data : Bytes,
  bit_len : Int,
) -> Unit {
  let full_bytes = bit_len / 8
  for i = 0; i < full_bytes; i = i + 1 {
    self.write_byte_unaligned(data[i])
  }
  let rem = bit_len % 8
  if rem > 0 {
    let last_b = data[full_bytes].to_int()
    for i = 0; i < rem; i = i + 1 {
      let bit = (last_b >> (7 - i)) & 1
      self.write_bit(bit)
    }
  }
}

///|
pub fn BitWriter::finish_bytes(self : BitWriter) -> (Bytes, Int) {
  let bits = self.total_bits
  if self.bit_pos > 0 {
    self.buf.write_byte(self.cur_byte.to_byte())
    self.cur_byte = 0
    self.bit_pos = 0
  }
  (self.buf.to_bytes(), bits)
}

///|
/// MSB-first bit-aligned UPER reader over immutable Bytes.
pub struct BitReader {
  data : Bytes
  mut byte_pos : Int
  mut bit_pos : Int // 0..7 bits consumed in current byte
  total_bits : Int
}

///|
pub fn BitReader::new(data : Bytes) -> BitReader {
  { data, byte_pos: 0, bit_pos: 0, total_bits: data.length() * 8 }
}

///|
pub fn BitReader::with_bit_len(data : Bytes, total_bits : Int) -> BitReader {
  { data, byte_pos: 0, bit_pos: 0, total_bits }
}

///|
pub fn BitReader::bits_read(self : BitReader) -> Int {
  self.byte_pos * 8 + self.bit_pos
}

///|
pub fn BitReader::remaining_bits(self : BitReader) -> Int {
  self.total_bits - self.bits_read()
}

///|
pub fn BitReader::read_bit(self : BitReader) -> Int raise PerError {
  if self.bits_read() >= self.total_bits || self.byte_pos >= self.data.length() {
    raise UnexpectedEof
  }
  let cur = self.data[self.byte_pos].to_int()
  let bit = (cur >> (7 - self.bit_pos)) & 1
  self.bit_pos += 1
  if self.bit_pos == 8 {
    self.bit_pos = 0
    self.byte_pos += 1
  }
  bit
}

///|
pub fn BitReader::read_bits_u64(
  self : BitReader,
  nbits : Int,
) -> UInt64 raise PerError {
  if nbits < 0 || nbits > 64 {
    raise InvalidValue("bit width out of u64 range")
  }
  if self.remaining_bits() < nbits {
    raise UnexpectedEof
  }
  let mut acc = 0UL
  for i = 0; i < nbits; i = i + 1 {
    acc = (acc << 1) | self.read_bit().to_uint64()
  }
  acc
}

///|
pub fn BitReader::read_bits_bigint(
  self : BitReader,
  nbits : Int,
) -> @bigint.BigInt raise PerError {
  if self.remaining_bits() < nbits {
    raise UnexpectedEof
  }
  let mut acc = @bigint.BigInt::from_int(0)
  let one = @bigint.BigInt::from_int(1)
  for i = 0; i < nbits; i = i + 1 {
    let b = self.read_bit()
    acc = acc << 1
    if b != 0 {
      acc = acc | one
    }
  }
  acc
}

///|
pub fn BitReader::read_bytes_unaligned(
  self : BitReader,
  len : Int,
) -> Bytes raise PerError {
  if len < 0 || self.remaining_bits() < len * 8 {
    raise UnexpectedEof
  }
  let arr : Array[Byte] = Array::make(len, b'\x00')
  for i = 0; i < len; i = i + 1 {
    arr[i] = self.read_bits_u64(8).to_byte()
  }
  Bytes::from_array(arr)
}

///|
pub fn BitReader::read_bit_string_unaligned(
  self : BitReader,
  bit_len : Int,
) -> Bytes raise PerError {
  if bit_len < 0 || self.remaining_bits() < bit_len {
    raise UnexpectedEof
  }
  let nbytes = (bit_len + 7) / 8
  let arr : Array[Byte] = Array::make(nbytes, b'\x00')
  let full = bit_len / 8
  for i = 0; i < full; i = i + 1 {
    arr[i] = self.read_bits_u64(8).to_byte()
  }
  let rem = bit_len % 8
  if rem > 0 {
    let v = self.read_bits_u64(rem).to_int()
    arr[full] = (v << (8 - rem)).to_byte()
  }
  Bytes::from_array(arr)
}
