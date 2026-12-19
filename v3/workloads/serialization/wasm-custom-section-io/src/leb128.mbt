///|
/// LEB128 encoder/decoder and strict Wasm binary reader with bounds traps.

pub suberror WasmDecodeError {
  UnexpectedEof
  InvalidMagic(UInt)
  UnsupportedVersion(UInt)
  Leb128Overflow
  BoundsTrap(Int, Int)
  InvalidSectionOrder(Byte)
  InvalidEncoding(Int)
}

pub fn write_u32_leb(buf : @buffer.Buffer, val : UInt) -> Unit {
  let mut v = val
  while true {
    let byte = (v & 0x7fU).to_byte()
    v = v >> 7
    if v == 0U {
      buf.write_byte(byte)
      break
    } else {
      buf.write_byte((byte.to_int() | 0x80).to_byte())
    }
  }
}

pub fn write_i32_leb(buf : @buffer.Buffer, val : Int) -> Unit {
  let mut v = val
  while true {
    let byte = v & 0x7f
    v = v >> 7
    let sign_bit = (byte & 0x40) != 0
    if (v == 0 && !sign_bit) || (v == -1 && sign_bit) {
      buf.write_byte(byte.to_byte())
      break
    } else {
      buf.write_byte((byte | 0x80).to_byte())
    }
  }
}

pub fn write_utf8_name(buf : @buffer.Buffer, s : String) -> Unit {
  let bytes : Array[Byte] = []
  for ch in s {
    bytes.push((ch.to_int() & 0x7f).to_byte())
  }
  write_u32_leb(buf, bytes.length().reinterpret_as_uint())
  for b in bytes {
    buf.write_byte(b)
  }
}

pub struct WasmReader {
  data : Array[Byte]
  mut pos : Int
  end : Int
}

pub fn WasmReader::new(data : Array[Byte]) -> WasmReader {
  { data, pos: 0, end: data.length() }
}

pub fn WasmReader::slice(data : Array[Byte], start : Int, end : Int) -> WasmReader {
  { data, pos: start, end }
}

pub fn WasmReader::remaining(self : WasmReader) -> Int {
  self.end - self.pos
}

pub fn WasmReader::read_byte(self : WasmReader) -> Byte raise WasmDecodeError {
  if self.pos >= self.end {
    raise UnexpectedEof
  }
  let b = self.data[self.pos]
  self.pos += 1
  b
}

pub fn WasmReader::read_u32_le(self : WasmReader) -> UInt raise WasmDecodeError {
  if self.pos + 4 > self.end {
    raise BoundsTrap(4, self.remaining())
  }
  let b0 = self.data[self.pos].to_uint()
  let b1 = self.data[self.pos + 1].to_uint()
  let b2 = self.data[self.pos + 2].to_uint()
  let b3 = self.data[self.pos + 3].to_uint()
  self.pos += 4
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

pub fn WasmReader::read_u32_leb(self : WasmReader) -> UInt raise WasmDecodeError {
  let mut result = 0U
  let mut shift = 0
  for i = 0; i < 5; i = i + 1 {
    let b = self.read_byte().to_uint()
    if i == 4 && (b & 0xf0U) != 0U {
      raise Leb128Overflow
    }
    result = result | ((b & 0x7fU) << shift)
    if (b & 0x80U) == 0U {
      return result
    }
    shift += 7
  }
  raise Leb128Overflow
}

pub fn WasmReader::read_i32_leb(self : WasmReader) -> Int raise WasmDecodeError {
  let mut result = 0
  let mut shift = 0
  for i = 0; i < 5; i = i + 1 {
    let b = self.read_byte().to_int()
    result = result | ((b & 0x7f) << shift)
    shift += 7
    if (b & 0x80) == 0 {
      if shift < 32 && (b & 0x40) != 0 {
        result = result | (-1 << shift)
      }
      return result
    }
    if i == 4 {
      raise Leb128Overflow
    }
  }
  raise Leb128Overflow
}

pub fn WasmReader::read_bytes(self : WasmReader, n : Int) -> Array[Byte] raise WasmDecodeError {
  if n < 0 || self.pos + n > self.end {
    raise BoundsTrap(n, self.remaining())
  }
  let out = Array::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    out[i] = self.data[self.pos + i]
  }
  self.pos += n
  out
}

pub fn WasmReader::read_name(self : WasmReader) -> String raise WasmDecodeError {
  let len = self.read_u32_leb().reinterpret_as_int()
  let bs = self.read_bytes(len)
  let sb = StringBuilder::new()
  for b in bs {
    sb.write_char(b.to_int().unsafe_to_char())
  }
  sb.to_string()
}
