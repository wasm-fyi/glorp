// RFC 7932 LSB-first BitWriter and BitReader with bulk-memory byte operations.

priv struct BitWriter {
  mut buf : FixedArray[Byte]
  mut byte_pos : Int
  mut bit_acc : UInt64
  mut bit_cnt : Int
}

fn BitWriter::new(initial_cap : Int) -> BitWriter {
  {
    buf: FixedArray::make(initial_cap, b'\x00'),
    byte_pos: 0,
    bit_acc: 0UL,
    bit_cnt: 0,
  }
}

fn BitWriter::ensure(self : BitWriter, extra : Int) -> Unit {
  let need = self.byte_pos + extra + 16
  if need <= self.buf.length() {
    return
  }
  let mut new_cap = self.buf.length() * 2
  while new_cap < need {
    new_cap = new_cap * 2
  }
  let next = FixedArray::make(new_cap, b'\x00')
  FixedArray::unsafe_blit(next, 0, self.buf, 0, self.byte_pos)
  self.buf = next
}

fn BitWriter::write_bits(self : BitWriter, nbits : Int, val : Int) -> Unit {
  if nbits <= 0 {
    return
  }
  let mask = if nbits >= 32 {
    0xFFFFFFFFUL
  } else {
    (1UL << nbits) - 1UL
  }
  self.bit_acc = self.bit_acc | ((val.reinterpret_as_uint().to_uint64() & mask) << self.bit_cnt)
  self.bit_cnt = self.bit_cnt + nbits
  if self.bit_cnt >= 32 {
    self.ensure(8)
    while self.bit_cnt >= 8 {
      self.buf[self.byte_pos] = (self.bit_acc & 0xFFUL).to_int().to_byte()
      self.byte_pos = self.byte_pos + 1
      self.bit_acc = self.bit_acc >> 8
      self.bit_cnt = self.bit_cnt - 8
    }
  }
}

fn BitWriter::align_to_byte(self : BitWriter) -> Unit {
  let rem = self.bit_cnt & 7
  if rem != 0 {
    self.write_bits(8 - rem, 0)
  }
  self.ensure(8)
  while self.bit_cnt >= 8 {
    self.buf[self.byte_pos] = (self.bit_acc & 0xFFUL).to_int().to_byte()
    self.byte_pos = self.byte_pos + 1
    self.bit_acc = self.bit_acc >> 8
    self.bit_cnt = self.bit_cnt - 8
  }
}

fn BitWriter::write_raw_bytes(self : BitWriter, src : FixedArray[Byte], src_off : Int, len : Int) -> Unit {
  self.align_to_byte()
  self.ensure(len)
  FixedArray::unsafe_blit(self.buf, self.byte_pos, src, src_off, len)
  self.byte_pos = self.byte_pos + len
}

fn BitWriter::finish(self : BitWriter) -> (FixedArray[Byte], Int) {
  self.align_to_byte()
  (self.buf, self.byte_pos)
}

priv struct BitReader {
  data : FixedArray[Byte]
  len : Int
  mut byte_pos : Int
  mut bit_acc : UInt64
  mut bit_cnt : Int
}

fn BitReader::new(data : FixedArray[Byte], len : Int) -> BitReader {
  { data, len, byte_pos: 0, bit_acc: 0UL, bit_cnt: 0 }
}

fn BitReader::refill(self : BitReader) -> Unit {
  while self.bit_cnt <= 56 && self.byte_pos < self.len {
    let b = self.data[self.byte_pos].to_int().to_uint64()
    self.bit_acc = self.bit_acc | (b << self.bit_cnt)
    self.byte_pos = self.byte_pos + 1
    self.bit_cnt = self.bit_cnt + 8
  }
}

fn BitReader::peek_bits(self : BitReader, nbits : Int) -> Int {
  if self.bit_cnt < nbits {
    self.refill()
  }
  let mask = (1UL << nbits) - 1UL
  (self.bit_acc & mask).to_int()
}

fn BitReader::drop_bits(self : BitReader, nbits : Int) -> Unit {
  self.bit_acc = self.bit_acc >> nbits
  self.bit_cnt = self.bit_cnt - nbits
}

fn BitReader::read_bits(self : BitReader, nbits : Int) -> Int {
  if nbits == 0 {
    return 0
  }
  if self.bit_cnt < nbits {
    self.refill()
  }
  let mask = (1UL << nbits) - 1UL
  let v = (self.bit_acc & mask).to_int()
  self.bit_acc = self.bit_acc >> nbits
  self.bit_cnt = self.bit_cnt - nbits
  v
}

fn BitReader::align_to_byte(self : BitReader) -> Unit {
  let rem = self.bit_cnt & 7
  if rem != 0 {
    self.drop_bits(rem)
  }
}

fn BitReader::read_raw_bytes(self : BitReader, dst : FixedArray[Byte], dst_off : Int, count : Int) -> Unit {
  self.align_to_byte()
  // Return any buffered whole bytes back to byte_pos
  let back = self.bit_cnt >> 3
  self.byte_pos = self.byte_pos - back
  self.bit_acc = 0UL
  self.bit_cnt = 0
  // Bulk-memory copy
  FixedArray::unsafe_blit(dst, dst_off, self.data, self.byte_pos, count)
  self.byte_pos = self.byte_pos + count
}
