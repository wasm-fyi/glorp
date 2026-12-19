// ============================================================================
// LZ77 Token Bitstream Codec & Lossless Round-Trip Decoder
// ============================================================================

fn write_varint(buf : @buffer.Buffer, val : Int) -> Unit {
  let mut v = val.reinterpret_as_uint()
  while true {
    let b = (v & 0x7fU).to_byte()
    v = v >> 7
    if v == 0U {
      buf.write_byte(b)
      break
    } else {
      buf.write_byte((b.to_int() | 0x80).to_byte())
    }
  }
}

fn read_varint(data : Bytes, pos : Int) -> (Int, Int) {
  let mut res = 0U
  let mut shift = 0
  let mut idx = pos
  while idx < data.length() {
    let b = data[idx].to_int()
    idx = idx + 1
    res = res | ((b & 0x7f).reinterpret_as_uint() << shift)
    if (b & 0x80) == 0 {
      break
    }
    shift = shift + 7
  }
  (res.reinterpret_as_int(), idx)
}

fn encode_lz77(tokens : Array[LzToken]) -> Bytes {
  let buf = @buffer.Buffer(capacity=tokens.length() * 3 + 16)
  buf.write_byte(b'S')
  buf.write_byte(b'L')
  buf.write_byte(b'Z')
  buf.write_byte(b'7')
  write_varint(buf, tokens.length())

  // Pack literal runs & match commands cleanly
  let mut i = 0
  while i < tokens.length() {
    match tokens[i] {
      Lit(_) => {
        let mut run = 0
        while i + run < tokens.length() && run < 127 {
          match tokens[i + run] {
            Lit(_) => run = run + 1
            Match(_, _) => break
          }
        }
        // Header byte < 128 => literal run of `run` bytes
        buf.write_byte(run.to_byte())
        for k = 0; k < run; k = k + 1 {
          match tokens[i + k] {
            Lit(b) => buf.write_byte(b)
            Match(_, _) => ()
          }
        }
        i = i + run
      }
      Match(dist, len) => {
        // Header byte >= 128 => match command
        buf.write_byte(b'\x80')
        write_varint(buf, dist)
        write_varint(buf, len)
        i = i + 1
      }
    }
  }
  buf.to_bytes()
}

fn decode_lz77(encoded : Bytes) -> Bytes {
  if encoded.length() < 5 || encoded[0] != b'S' || encoded[1] != b'L' {
    return b""
  }
  let (tok_count, pos0) = read_varint(encoded, 4)
  let mut pos = pos0
  let out : Array[Byte] = []
  let mut seen = 0

  while seen < tok_count && pos < encoded.length() {
    let hdr = encoded[pos].to_int()
    pos = pos + 1
    if hdr < 128 {
      for _k = 0; _k < hdr; _k = _k + 1 {
        out.push(encoded[pos])
        pos = pos + 1
      }
      seen = seen + hdr
    } else {
      let (dist, p1) = read_varint(encoded, pos)
      let (len, p2) = read_varint(encoded, p1)
      pos = p2
      for _k = 0; _k < len; _k = _k + 1 {
        let b = out[out.length() - dist]
        out.push(b)
      }
      seen = seen + 1
    }
  }

  let buf = @buffer.Buffer(capacity=out.length())
  for i = 0; i < out.length(); i = i + 1 {
    buf.write_byte(out[i])
  }
  buf.to_bytes()
}
