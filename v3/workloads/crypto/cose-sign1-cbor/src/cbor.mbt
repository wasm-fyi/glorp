/// RFC 8949 CBOR WasmGC AST, deterministic encoder, and exception-raising decoder.

priv suberror CborError {
  UnexpectedEof
  UnsupportedAdditionalInfo(Int)
  IndefiniteLengthForbidden
  TrailingBytes
}

priv enum CborValue {
  CUint(UInt64)
  CNint(UInt64) // represents -1 - val
  CBytes(Bytes)
  CText(Bytes)  // UTF-8 bytes
  CArray(Array[CborValue])
  CMap(Array[(CborValue, CborValue)])
  CTag(UInt64, CborValue)
  CSimple(Int)
}

priv struct CborReader {
  data : Bytes
  mut pos : Int
}

fn CborReader::read_byte(self : CborReader) -> Int raise CborError {
  if self.pos >= self.data.length() {
    raise UnexpectedEof
  }
  let b = self.data[self.pos].to_int()
  self.pos = self.pos + 1
  b
}

fn CborReader::read_uint_arg(self : CborReader, ai : Int) -> UInt64 raise CborError {
  if ai < 24 {
    return ai.to_uint64()
  }
  if ai == 24 {
    return self.read_byte().to_uint64()
  }
  if ai == 25 {
    let b0 = self.read_byte().to_uint64()
    let b1 = self.read_byte().to_uint64()
    return (b0 << 8) | b1
  }
  if ai == 26 {
    let mut acc = 0UL
    for i = 0; i < 4; i = i + 1 {
      acc = (acc << 8) | self.read_byte().to_uint64()
    }
    return acc
  }
  if ai == 27 {
    let mut acc = 0UL
    for i = 0; i < 8; i = i + 1 {
      acc = (acc << 8) | self.read_byte().to_uint64()
    }
    return acc
  }
  if ai == 31 {
    raise IndefiniteLengthForbidden
  }
  raise UnsupportedAdditionalInfo(ai)
}

fn CborReader::read_slice(self : CborReader, n : Int) -> Bytes raise CborError {
  if n < 0 || self.pos + n > self.data.length() {
    raise UnexpectedEof
  }
  let out = FixedArray::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    out[i] = self.data[self.pos + i]
  }
  self.pos = self.pos + n
  Bytes::from_array(out)
}

fn CborReader::decode_item(self : CborReader) -> CborValue raise CborError {
  let ib = self.read_byte()
  let major = (ib >> 5) & 7
  let ai = ib & 31
  if major == 0 {
    return CUint(self.read_uint_arg(ai))
  }
  if major == 1 {
    return CNint(self.read_uint_arg(ai))
  }
  if major == 2 {
    let len = self.read_uint_arg(ai).to_int()
    return CBytes(self.read_slice(len))
  }
  if major == 3 {
    let len = self.read_uint_arg(ai).to_int()
    return CText(self.read_slice(len))
  }
  if major == 4 {
    let len = self.read_uint_arg(ai).to_int()
    let arr : Array[CborValue] = []
    for i = 0; i < len; i = i + 1 {
      arr.push(self.decode_item())
    }
    return CArray(arr)
  }
  if major == 5 {
    let len = self.read_uint_arg(ai).to_int()
    let pairs : Array[(CborValue, CborValue)] = []
    for i = 0; i < len; i = i + 1 {
      let k = self.decode_item()
      let v = self.decode_item()
      pairs.push((k, v))
    }
    return CMap(pairs)
  }
  if major == 6 {
    let tag = self.read_uint_arg(ai)
    let inner = self.decode_item()
    return CTag(tag, inner)
  }
  CSimple(self.read_uint_arg(ai).to_int())
}

fn cbor_decode(data : Bytes) -> CborValue raise CborError {
  let r : CborReader = { data, pos: 0 }
  let v = r.decode_item()
  if r.pos != data.length() {
    raise TrailingBytes
  }
  v
}

fn cbor_write_head(buf : Buffer, major : Int, arg : UInt64) -> Unit {
  let m = (major & 7) << 5
  if arg < 24UL {
    buf.write_byte((m | arg.to_int()).to_byte())
  } else if arg <= 0xFFUL {
    buf.write_byte((m | 24).to_byte())
    buf.write_byte((arg & 0xFFUL).to_byte())
  } else if arg <= 0xFFFFUL {
    buf.write_byte((m | 25).to_byte())
    buf.write_byte(((arg >> 8) & 0xFFUL).to_byte())
    buf.write_byte((arg & 0xFFUL).to_byte())
  } else if arg <= 0xFFFF_FFFFUL {
    buf.write_byte((m | 26).to_byte())
    buf.write_byte(((arg >> 24) & 0xFFUL).to_byte())
    buf.write_byte(((arg >> 16) & 0xFFUL).to_byte())
    buf.write_byte(((arg >> 8) & 0xFFUL).to_byte())
    buf.write_byte((arg & 0xFFUL).to_byte())
  } else {
    buf.write_byte((m | 27).to_byte())
    for b = 7; b >= 0; b = b - 1 {
      buf.write_byte(((arg >> (b * 8)) & 0xFFUL).to_byte())
    }
  }
}

fn cbor_encode_into(buf : Buffer, val : CborValue) -> Unit {
  match val {
    CUint(n) => cbor_write_head(buf, 0, n)
    CNint(n) => cbor_write_head(buf, 1, n)
    CBytes(bs) => {
      cbor_write_head(buf, 2, bs.length().to_uint64())
      buf.write_bytesview(bs)
    }
    CText(ts) => {
      cbor_write_head(buf, 3, ts.length().to_uint64())
      buf.write_bytesview(ts)
    }
    CArray(arr) => {
      cbor_write_head(buf, 4, arr.length().to_uint64())
      for i = 0; i < arr.length(); i = i + 1 {
        cbor_encode_into(buf, arr[i])
      }
    }
    CMap(pairs) => {
      cbor_write_head(buf, 5, pairs.length().to_uint64())
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, v) = pairs[i]
        cbor_encode_into(buf, k)
        cbor_encode_into(buf, v)
      }
    }
    CTag(tag, inner) => {
      cbor_write_head(buf, 6, tag)
      cbor_encode_into(buf, inner)
    }
    CSimple(s) => cbor_write_head(buf, 7, s.to_uint64())
  }
}

fn cbor_encode(val : CborValue) -> Bytes {
  let buf = Buffer()
  cbor_encode_into(buf, val)
  buf.to_bytes()
}
