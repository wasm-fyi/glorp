/// Bit-level writer/reader, ZigZag + ULEB128 varint coding, and CLERS opcode
/// prefix-free encoding for Edgebreaker streams.

pub enum ClersOp {
  OpC
  OpL
  OpE
  OpR
  OpS
}

pub struct BitWriter {
  bytes : Array[Byte]
  mut cur : UInt
  mut bits : Int
  mut total_bits : Int
}

pub fn BitWriter::new() -> BitWriter {
  { bytes: [], cur: 0U, bits: 0, total_bits: 0 }
}

pub fn BitWriter::write_bit(self : BitWriter, b : UInt) -> Unit {
  self.cur = (self.cur << 1) | (b & 1U)
  self.bits = self.bits + 1
  self.total_bits = self.total_bits + 1
  if self.bits == 8 {
    self.bytes.push(self.cur.to_byte())
    self.cur = 0U
    self.bits = 0
  }
}

pub fn BitWriter::write_bits(self : BitWriter, val : UInt, count : Int) -> Unit {
  for i = count - 1; i >= 0; i = i - 1 {
    self.write_bit((val >> i) & 1U)
  }
}

pub fn BitWriter::write_clers(self : BitWriter, op : ClersOp) -> Unit {
  match op {
    OpC => self.write_bit(0U) // 0 (1 bit)
    OpS => self.write_bits(0b100U, 3) // 100
    OpR => self.write_bits(0b101U, 3) // 101
    OpL => self.write_bits(0b110U, 3) // 110
    OpE => self.write_bits(0b111U, 3) // 111
  }
}

pub fn BitWriter::finish(self : BitWriter) -> (Array[Byte], Int) {
  if self.bits > 0 {
    let padded = self.cur << (8 - self.bits)
    self.bytes.push(padded.to_byte())
    self.cur = 0U
    self.bits = 0
  }
  (self.bytes, self.total_bits)
}

pub struct BitReader {
  bytes : Array[Byte]
  mut byte_idx : Int
  mut bit_idx : Int
}

pub fn BitReader::new(bytes : Array[Byte]) -> BitReader {
  { bytes, byte_idx: 0, bit_idx: 0 }
}

pub fn BitReader::read_bit(self : BitReader) -> UInt {
  let b = self.bytes[self.byte_idx].to_uint()
  let shift = 7 - self.bit_idx
  let bit = (b >> shift) & 1U
  self.bit_idx = self.bit_idx + 1
  if self.bit_idx == 8 {
    self.bit_idx = 0
    self.byte_idx = self.byte_idx + 1
  }
  bit
}

pub fn BitReader::read_clers(self : BitReader) -> ClersOp {
  if self.read_bit() == 0U {
    return OpC
  }
  let b1 = self.read_bit()
  let b2 = self.read_bit()
  let code = (b1 << 1) | b2
  match code {
    0U => OpS
    1U => OpR
    2U => OpL
    _ => OpE
  }
}

pub fn zigzag_encode(v : Int) -> UInt {
  let u = v.reinterpret_as_uint()
  let sign = (v >> 31).reinterpret_as_uint()
  (u << 1) ^ sign
}

pub fn zigzag_decode(z : UInt) -> Int {
  let shifted = (z >> 1).reinterpret_as_int()
  let neg = -((z & 1U).reinterpret_as_int())
  shifted ^ neg
}

pub fn write_varint(buf : Array[Byte], val : UInt) -> Unit {
  let mut v = val
  while true {
    let lo = v & 0x7FU
    v = v >> 7
    if v == 0U {
      buf.push(lo.to_byte())
      break
    } else {
      buf.push((lo | 0x80U).to_byte())
    }
  }
}

pub fn read_varint(buf : Array[Byte], pos_ref : FixedArray[Int]) -> UInt {
  let mut res = 0U
  let mut shift = 0
  let mut pos = pos_ref[0]
  while pos < buf.length() {
    let b = buf[pos].to_uint()
    pos = pos + 1
    res = res | ((b & 0x7FU) << shift)
    if (b & 0x80U) == 0U {
      break
    }
    shift = shift + 7
  }
  pos_ref[0] = pos
  res
}
