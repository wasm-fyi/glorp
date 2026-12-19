pub const MAX_OFFSET : Int = 4096

pub struct EliasTable {
  bits : FixedArray[Int]
}

pub fn EliasTable::new() -> EliasTable {
  let n = MAX_OFFSET + 64
  let bits = FixedArray::make(n, 1)
  let mut i = 2
  while i < n {
    bits[i] = bits[i >> 1] + 2
    i += 1
  }
  { bits, }
}

pub fn EliasTable::cost(self : EliasTable, value : Int) -> Int {
  if value < self.bits.length() {
    self.bits[value]
  } else {
    let mut v = value
    let mut b = 1
    while v > 1 {
      v = v >> 1
      b += 2
    }
    b
  }
}

pub struct BitWriter {
  mut bit_mask : Int
  mut byte_pos : Int
  mut cur_byte : Int
  mut total_bits : Int
  data : Array[Byte]
}

pub fn BitWriter::new() -> BitWriter {
  {
    bit_mask: 0,
    byte_pos: -1,
    cur_byte: 0,
    total_bits: 0,
    data: Array::make(0, b'\x00'),
  }
}

pub fn BitWriter::write_byte(self : BitWriter, b : Byte) -> Unit {
  self.data.push(b)
}

pub fn BitWriter::write_bit(self : BitWriter, bit : Int) -> Unit {
  if self.bit_mask == 0 {
    self.bit_mask = 128
    self.byte_pos = self.data.length()
    self.data.push(b'\x00')
    self.cur_byte = 0
  }
  if (bit & 1) != 0 {
    self.cur_byte = self.cur_byte | self.bit_mask
    self.data[self.byte_pos] = self.cur_byte.to_byte()
  }
  self.bit_mask = self.bit_mask >> 1
  self.total_bits += 1
}

pub fn BitWriter::write_gamma(self : BitWriter, value : Int) -> Unit {
  let mut mask = 1
  while (mask << 1) <= value {
    mask = mask << 1
  }
  mask = mask >> 1
  while mask > 0 {
    self.write_bit(0)
    self.write_bit(if (value & mask) != 0 { 1 } else { 0 })
    mask = mask >> 1
  }
  self.write_bit(1)
}

pub fn BitWriter::write_7bits_msb_offset(self : BitWriter, lsb7 : Int) -> Unit {
  let mut m = 64
  while m > 0 {
    self.write_bit(if (lsb7 & m) != 0 { 1 } else { 0 })
    m = m >> 1
  }
}

pub struct BitReader {
  data : Array[Byte]
  mut pos : Int
  mut bit_mask : Int
  mut bit_byte : Int
}

pub fn BitReader::new(data : Array[Byte]) -> BitReader {
  { data, pos: 0, bit_mask: 0, bit_byte: 0 }
}

pub fn BitReader::read_byte(self : BitReader) -> Byte {
  let b = self.data[self.pos]
  self.pos += 1
  b
}

pub fn BitReader::read_bit(self : BitReader) -> Int {
  if self.bit_mask == 0 {
    self.bit_byte = self.read_byte().to_int()
    self.bit_mask = 128
  }
  let res = if (self.bit_byte & self.bit_mask) != 0 { 1 } else { 0 }
  self.bit_mask = self.bit_mask >> 1
  res
}

pub fn BitReader::read_gamma(self : BitReader) -> Int {
  let mut value = 1
  while self.read_bit() == 0 {
    value = (value << 1) | self.read_bit()
  }
  value
}

pub fn BitReader::read_7bits(self : BitReader) -> Int {
  let mut v = 0
  let mut i = 0
  while i < 7 {
    v = (v << 1) | self.read_bit()
    i += 1
  }
  v
}
