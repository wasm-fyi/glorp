/// JPEG JFIF byte-stuffed bit writer and bit reader.

pub struct BitWriter {
  buf : Array[Byte]
  mut bit_buf : Int
  mut bit_cnt : Int
}

pub fn BitWriter::new() -> BitWriter {
  { buf: [], bit_buf: 0, bit_cnt: 0 }
}

pub fn BitWriter::write_byte(self : BitWriter, b : Int) -> Unit {
  self.buf.push((b & 0xFF).to_byte())
}

pub fn BitWriter::write_u16_be(self : BitWriter, v : Int) -> Unit {
  self.write_byte((v >> 8) & 0xFF)
  self.write_byte(v & 0xFF)
}

pub fn BitWriter::write_bits(self : BitWriter, code : Int, nbits : Int) -> Unit {
  if nbits <= 0 {
    return
  }
  let mask = (1 << nbits) - 1
  self.bit_buf = (self.bit_buf << nbits) | (code & mask)
  self.bit_cnt = self.bit_cnt + nbits
  while self.bit_cnt >= 8 {
    self.bit_cnt = self.bit_cnt - 8
    let b = (self.bit_buf >> self.bit_cnt) & 0xFF
    self.write_byte(b)
    if b == 0xFF {
      self.write_byte(0x00)
    }
  }
}

pub fn BitWriter::flush_bits(self : BitWriter) -> Unit {
  if self.bit_cnt > 0 {
    let pad = 8 - self.bit_cnt
    self.write_bits((1 << pad) - 1, pad)
  }
  self.bit_buf = 0
  self.bit_cnt = 0
}

pub struct BitReader {
  data : Array[Byte]
  mut pos : Int
  mut bit_buf : Int
  mut bit_cnt : Int
}

pub fn BitReader::new(data : Array[Byte], start_pos : Int) -> BitReader {
  { data, pos: start_pos, bit_buf: 0, bit_cnt: 0 }
}

fn BitReader::next_scan_byte(self : BitReader) -> Int {
  if self.pos >= self.data.length() {
    return 0
  }
  let b = self.data[self.pos].to_int()
  self.pos = self.pos + 1
  if b == 0xFF && self.pos < self.data.length() {
    let next = self.data[self.pos].to_int()
    if next == 0x00 {
      self.pos = self.pos + 1
    } else {
      // Rewind before marker
      self.pos = self.pos - 1
      return 0
    }
  }
  b
}

pub fn BitReader::ensure_bits(self : BitReader, n : Int) -> Unit {
  while self.bit_cnt < n {
    let b = self.next_scan_byte()
    self.bit_buf = (self.bit_buf << 8) | b
    self.bit_cnt = self.bit_cnt + 8
  }
}

pub fn BitReader::read_bits(self : BitReader, n : Int) -> Int {
  if n <= 0 {
    return 0
  }
  self.ensure_bits(n)
  self.bit_cnt = self.bit_cnt - n
  (self.bit_buf >> self.bit_cnt) & ((1 << n) - 1)
}

pub fn BitReader::huff_decode(self : BitReader, tbl : HuffDecTable) -> Int {
  self.ensure_bits(8)
  let peek8 = (self.bit_buf >> (self.bit_cnt - 8)) & 0xFF
  let fl = tbl.fast_len[peek8]
  if fl > 0 {
    self.bit_cnt = self.bit_cnt - fl
    return tbl.fast_sym[peek8]
  }
  // Fallback ITU-T T.81 Figure F.16 bit-by-bit decode for codes > 8 bits
  let mut code = self.read_bits(1)
  let mut l = 1
  while l <= 16 {
    if tbl.maxcode[l] >= 0 && code <= tbl.maxcode[l] {
      let idx = tbl.valptr[l] + (code - tbl.mincode[l])
      return tbl.vals[idx]
    }
    l = l + 1
    code = (code << 1) | self.read_bits(1)
  }
  0
}
