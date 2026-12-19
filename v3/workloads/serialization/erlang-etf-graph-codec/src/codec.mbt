///|
fn write_u16_be(buf : Buffer, v : Int) -> Unit {
  buf.write_byte(((v >> 8) & 0xFF).to_byte())
  buf.write_byte((v & 0xFF).to_byte())
}

///|
fn read_u16_be(data : Bytes, pos : Int) -> Int raise EtfError {
  if pos + 2 > data.length() {
    raise TruncatedTerm
  }
  (data[pos].to_int() << 8) | data[pos + 1].to_int()
}

///|
fn read_u32_be(data : Bytes, pos : Int) -> UInt raise EtfError {
  if pos + 4 > data.length() {
    raise TruncatedTerm
  }
  (data[pos].to_uint() << 24) |
  (data[pos + 1].to_uint() << 16) |
  (data[pos + 2].to_uint() << 8) |
  data[pos + 3].to_uint()
}

///|
fn slice_bytes(data : Bytes, start : Int, end : Int) -> Bytes {
  let n = end - start
  let arr : Array[Byte] = Array::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    arr[i] = data[start + i]
  }
  Bytes::from_array(arr)
}

///|
fn string_to_utf8(s : String) -> Bytes {
  let buf = Buffer()
  for i = 0; i < s.length(); i = i + 1 {
    let cp = s[i].to_int()
    if cp < 0x80 {
      buf.write_byte(cp.to_byte())
    } else if cp < 0x800 {
      buf.write_byte((0xC0 | (cp >> 6)).to_byte())
      buf.write_byte((0x80 | (cp & 0x3F)).to_byte())
    } else {
      buf.write_byte((0xE0 | (cp >> 12)).to_byte())
      buf.write_byte((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      buf.write_byte((0x80 | (cp & 0x3F)).to_byte())
    }
  }
  buf.to_bytes()
}

///|
fn utf8_to_string(data : Bytes, start : Int, len : Int) -> String raise EtfError {
  if start + len > data.length() {
    raise TruncatedTerm
  }
  let sb = StringBuilder()
  let mut i = start
  let end = start + len
  while i < end {
    let b0 = data[i].to_int()
    if b0 < 0x80 {
      sb.write_char(Int::unsafe_to_char(b0))
      i += 1
    } else if (b0 & 0xE0) == 0xC0 {
      if i + 1 >= end {
        raise InvalidUtf8Atom
      }
      let b1 = data[i + 1].to_int()
      sb.write_char(Int::unsafe_to_char(((b0 & 0x1F) << 6) | (b1 & 0x3F)))
      i += 2
    } else if (b0 & 0xF0) == 0xE0 {
      if i + 2 >= end {
        raise InvalidUtf8Atom
      }
      let b1 = data[i + 1].to_int()
      let b2 = data[i + 2].to_int()
      sb.write_char(
        Int::unsafe_to_char(((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)),
      )
      i += 3
    } else {
      raise InvalidUtf8Atom
    }
  }
  sb.to_string()
}

///|
fn encode_atom_raw(buf : Buffer, s : String) -> Unit {
  let utf8 = string_to_utf8(s)
  if utf8.length() <= 255 {
    buf.write_byte(b'\x77') // 119 SMALL_ATOM_UTF8_EXT
    buf.write_byte(utf8.length().to_byte())
  } else {
    buf.write_byte(b'\x76') // 118 ATOM_UTF8_EXT
    write_u16_be(buf, utf8.length())
  }
  buf.write_bytesview(utf8[:])
}

///|
fn encode_atom_maybe_cached(
  buf : Buffer,
  s : String,
  cache : AtomCache?,
  batch_atoms : Array[(Int, String, Bool)],
  batch_map : @hashmap.HashMap[String, Int],
) -> Unit {
  match cache {
    Some(c) =>
      if batch_atoms.length() < 255 {
        let idx = c.get_or_plan(s, batch_atoms, batch_map)
        buf.write_byte(b'\x52') // 82 ATOM_CACHE_REF
        buf.write_byte(idx.to_byte())
      } else {
        encode_atom_raw(buf, s)
      }
    None => encode_atom_raw(buf, s)
  }
}

///|
fn encode_term_inner(
  buf : Buffer,
  term : ErlTerm,
  cache : AtomCache?,
  batch_atoms : Array[(Int, String, Bool)],
  batch_map : @hashmap.HashMap[String, Int],
) -> Unit {
  match term {
    SmallInt(v) => {
      if v >= 0 && v <= 255 {
        buf.write_byte(b'\x61') // 97
        buf.write_byte(v.to_byte())
      } else {
        buf.write_byte(b'\x62') // 98
        buf.write_uint_be(v.reinterpret_as_uint())
      }
    }
    Int32(v) => {
      buf.write_byte(b'\x62') // 98
      buf.write_uint_be(v.reinterpret_as_uint())
    }
    Float64(v) => {
      buf.write_byte(b'\x46') // 70 NEW_FLOAT_EXT
      buf.write_uint64_be(v.reinterpret_as_uint64())
    }
    BigInt(v) => {
      let zero = @bigint.BigInt::from_int(0)
      let mask = @bigint.BigInt::from_int(0xFF)
      let neg = v < zero
      let mut mag = if neg { -v } else { v }
      let digits : Array[Byte] = []
      while mag > zero {
        digits.push((mag & mask).to_int().to_byte())
        mag = mag >> 8
      }
      if digits.length() <= 255 {
        buf.write_byte(b'\x6e') // 110 SMALL_BIG_EXT
        buf.write_byte(digits.length().to_byte())
      } else {
        buf.write_byte(b'\x6f') // 111 LARGE_BIG_EXT
        buf.write_uint_be(digits.length().reinterpret_as_uint())
      }
      buf.write_byte(if neg { b'\x01' } else { b'\x00' })
      for i = 0; i < digits.length(); i = i + 1 {
        buf.write_byte(digits[i])
      }
    }
    Atom(s) => encode_atom_maybe_cached(buf, s, cache, batch_atoms, batch_map)
    SmallTuple(items) => {
      if items.length() <= 255 {
        buf.write_byte(b'\x68') // 104 SMALL_TUPLE_EXT
        buf.write_byte(items.length().to_byte())
      } else {
        buf.write_byte(b'\x69') // 105 LARGE_TUPLE_EXT
        buf.write_uint_be(items.length().reinterpret_as_uint())
      }
      for i = 0; i < items.length(); i = i + 1 {
        encode_term_inner(buf, items[i], cache, batch_atoms, batch_map)
      }
    }
    LargeTuple(items) => {
      buf.write_byte(b'\x69') // 105 LARGE_TUPLE_EXT
      buf.write_uint_be(items.length().reinterpret_as_uint())
      for i = 0; i < items.length(); i = i + 1 {
        encode_term_inner(buf, items[i], cache, batch_atoms, batch_map)
      }
    }
    Nil => buf.write_byte(b'\x6a') // 106 NIL_EXT
    StringList(b) => {
      if b.length() <= 65535 {
        buf.write_byte(b'\x6b') // 107 STRING_EXT
        write_u16_be(buf, b.length())
        buf.write_bytesview(b[:])
      } else {
        buf.write_byte(b'\x6c') // 108 fallback
        buf.write_uint_be(b.length().reinterpret_as_uint())
        for i = 0; i < b.length(); i = i + 1 {
          buf.write_byte(b'\x61')
          buf.write_byte(b[i])
        }
        buf.write_byte(b'\x6a')
      }
    }
    List(items, tail) => {
      if items.length() == 0 {
        encode_term_inner(buf, tail, cache, batch_atoms, batch_map)
      } else {
        buf.write_byte(b'\x6c') // 108 LIST_EXT
        buf.write_uint_be(items.length().reinterpret_as_uint())
        for i = 0; i < items.length(); i = i + 1 {
          encode_term_inner(buf, items[i], cache, batch_atoms, batch_map)
        }
        encode_term_inner(buf, tail, cache, batch_atoms, batch_map)
      }
    }
    Binary(b) => {
      buf.write_byte(b'\x6d') // 109 BINARY_EXT
      buf.write_uint_be(b.length().reinterpret_as_uint())
      buf.write_bytesview(b[:])
    }
    BitBinary(b, bits) => {
      buf.write_byte(b'\x4d') // 77 BIT_BINARY_EXT
      buf.write_uint_be(b.length().reinterpret_as_uint())
      buf.write_byte(bits.to_byte())
      buf.write_bytesview(b[:])
    }
    Map(pairs) => {
      buf.write_byte(b'\x74') // 116 MAP_EXT
      buf.write_uint_be(pairs.length().reinterpret_as_uint())
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, v) = pairs[i]
        encode_term_inner(buf, k, cache, batch_atoms, batch_map)
        encode_term_inner(buf, v, cache, batch_atoms, batch_map)
      }
    }
    NewPid(node, id, serial, creation) => {
      buf.write_byte(b'\x58') // 88 NEW_PID_EXT
      encode_atom_maybe_cached(buf, node, cache, batch_atoms, batch_map)
      buf.write_uint_be(id)
      buf.write_uint_be(serial)
      buf.write_uint_be(creation)
    }
    NewerReference(node, creation, ids) => {
      buf.write_byte(b'\x5a') // 90 NEWER_REFERENCE_EXT
      write_u16_be(buf, ids.length())
      encode_atom_maybe_cached(buf, node, cache, batch_atoms, batch_map)
      buf.write_byte(((creation >> 24) & 0xFFU).reinterpret_as_int().to_byte())
      buf.write_byte(((creation >> 16) & 0xFFU).reinterpret_as_int().to_byte())
      buf.write_byte(((creation >> 8) & 0xFFU).reinterpret_as_int().to_byte())
      buf.write_byte((creation & 0xFFU).reinterpret_as_int().to_byte())
      for i = 0; i < ids.length(); i = i + 1 {
        buf.write_uint_be(ids[i])
      }
    }
    Export(m, f, arity) => {
      buf.write_byte(b'\x71') // 113 EXPORT_EXT
      encode_atom_maybe_cached(buf, m, cache, batch_atoms, batch_map)
      encode_atom_maybe_cached(buf, f, cache, batch_atoms, batch_map)
      buf.write_byte(b'\x61')
      buf.write_byte(arity.to_byte())
    }
  }
}

///|
/// Encode a standalone ETF binary starting with magic byte 131.
pub fn encode_etf(term : ErlTerm) -> Bytes {
  let out = Buffer()
  out.write_byte(b'\x83') // 131
  let dummy_atoms : Array[(Int, String, Bool)] = []
  let dummy_map : @hashmap.HashMap[String, Int] = @hashmap.HashMap::new()
  encode_term_inner(out, term, None, dummy_atoms, dummy_map)
  out.to_bytes()
}

///|
/// Encode a distributed Erlang packet with DISTRIBUTION_HEADER (131, 68) and AtomCache.
pub fn encode_dist_etf(
  cache : AtomCache,
  ctrl : ErlTerm,
  payload : ErlTerm?,
) -> Bytes {
  let body = Buffer()
  let batch_atoms : Array[(Int, String, Bool)] = []
  let batch_map : @hashmap.HashMap[String, Int] = @hashmap.HashMap::new()
  encode_term_inner(body, ctrl, Some(cache), batch_atoms, batch_map)
  match payload {
    Some(p) => encode_term_inner(body, p, Some(cache), batch_atoms, batch_map)
    None => ()
  }
  let nrefs = batch_atoms.length()
  let out = Buffer()
  out.write_byte(b'\x83') // 131
  out.write_byte(b'\x44') // 68 DISTRIBUTION_HEADER
  out.write_byte(nrefs.to_byte())
  if nrefs > 0 {
    let flag_bytes = (nrefs + 1) / 2 + 1 // +1 for LongAtoms flag nibble/byte
    let flags_arr : Array[Int] = Array::make(flag_bytes, 0)
    for i = 0; i < nrefs; i = i + 1 {
      let (global_slot, _, is_new) = batch_atoms[i]
      let seg = (global_slot >> 8) & 0x07
      let nibble = (if is_new { 0x08 } else { 0x00 }) | seg
      let bidx = i / 2
      if (i % 2) == 0 {
        flags_arr[bidx] = flags_arr[bidx] | nibble
      } else {
        flags_arr[bidx] = flags_arr[bidx] | (nibble << 4)
      }
    }
    // LongAtoms nibble = 0
    for i = 0; i < flag_bytes; i = i + 1 {
      out.write_byte(flags_arr[i].to_byte())
    }
    for i = 0; i < nrefs; i = i + 1 {
      let (global_slot, atom, is_new) = batch_atoms[i]
      let internal_idx = global_slot & 0xFF
      out.write_byte(internal_idx.to_byte())
      if is_new {
        let utf8 = string_to_utf8(atom)
        out.write_byte(utf8.length().to_byte())
        out.write_bytesview(utf8[:])
      }
    }
  }
  let body_bytes = body.to_bytes()
  out.write_bytesview(body_bytes[:])
  out.to_bytes()
}

///|
struct EtfCursor {
  data : Bytes
  mut pos : Int
}

///|
fn EtfCursor::read_u8(self : EtfCursor) -> Int raise EtfError {
  if self.pos >= self.data.length() {
    raise TruncatedTerm
  }
  let b = self.data[self.pos].to_int()
  self.pos += 1
  b
}

///|
fn EtfCursor::read_u16(self : EtfCursor) -> Int raise EtfError {
  let v = read_u16_be(self.data, self.pos)
  self.pos += 2
  v
}

///|
fn EtfCursor::read_u32(self : EtfCursor) -> UInt raise EtfError {
  let v = read_u32_be(self.data, self.pos)
  self.pos += 4
  v
}

///|
fn EtfCursor::read_bytes(self : EtfCursor, n : Int) -> Bytes raise EtfError {
  if n < 0 || self.pos + n > self.data.length() {
    raise TruncatedTerm
  }
  let b = slice_bytes(self.data, self.pos, self.pos + n)
  self.pos += n
  b
}

///|
fn decode_atom_only(
  cur : EtfCursor,
  dist_refs : Array[String],
) -> String raise EtfError {
  let tag = cur.read_u8()
  match tag {
    82 => {
      let ridx = cur.read_u8()
      if ridx < 0 || ridx >= dist_refs.length() {
        raise InvalidAtomCacheRef(ridx)
      }
      dist_refs[ridx]
    }
    119 => {
      let len = cur.read_u8()
      let s = utf8_to_string(cur.data, cur.pos, len)
      cur.pos += len
      s
    }
    118 => {
      let len = cur.read_u16()
      let s = utf8_to_string(cur.data, cur.pos, len)
      cur.pos += len
      s
    }
    _ => raise UnsupportedTag(tag)
  }
}

///|
fn decode_term_cursor(
  cur : EtfCursor,
  dist_refs : Array[String],
) -> ErlTerm raise EtfError {
  let tag = cur.read_u8()
  match tag {
    97 => SmallInt(cur.read_u8())
    98 => Int32(cur.read_u32().reinterpret_as_int())
    70 => {
      let hi = cur.read_u32().to_uint64()
      let lo = cur.read_u32().to_uint64()
      Float64(((hi << 32) | lo).reinterpret_as_double())
    }
    110 | 111 => {
      let n = if tag == 110 {
        cur.read_u8()
      } else {
        cur.read_u32().reinterpret_as_int()
      }
      let sign = cur.read_u8()
      let bytes = cur.read_bytes(n)
      let mut acc = @bigint.BigInt::from_int(0)
      for i = n - 1; i >= 0; i = i - 1 {
        acc = (acc << 8) + @bigint.BigInt::from_int(bytes[i].to_int())
      }
      if sign != 0 {
        acc = -acc
      }
      BigInt(acc)
    }
    82 => {
      let ridx = cur.read_u8()
      if ridx < 0 || ridx >= dist_refs.length() {
        raise InvalidAtomCacheRef(ridx)
      }
      Atom(dist_refs[ridx])
    }
    119 => {
      let len = cur.read_u8()
      let s = utf8_to_string(cur.data, cur.pos, len)
      cur.pos += len
      Atom(s)
    }
    118 => {
      let len = cur.read_u16()
      let s = utf8_to_string(cur.data, cur.pos, len)
      cur.pos += len
      Atom(s)
    }
    104 | 105 => {
      let arity = if tag == 104 {
        cur.read_u8()
      } else {
        cur.read_u32().reinterpret_as_int()
      }
      let items : Array[ErlTerm] = []
      for i = 0; i < arity; i = i + 1 {
        items.push(decode_term_cursor(cur, dist_refs))
      }
      if tag == 104 {
        SmallTuple(items)
      } else {
        LargeTuple(items)
      }
    }
    106 => Nil
    107 => {
      let len = cur.read_u16()
      StringList(cur.read_bytes(len))
    }
    108 => {
      let len = cur.read_u32().reinterpret_as_int()
      let items : Array[ErlTerm] = []
      for i = 0; i < len; i = i + 1 {
        items.push(decode_term_cursor(cur, dist_refs))
      }
      let tail = decode_term_cursor(cur, dist_refs)
      List(items, tail)
    }
    109 => {
      let len = cur.read_u32().reinterpret_as_int()
      Binary(cur.read_bytes(len))
    }
    77 => {
      let len = cur.read_u32().reinterpret_as_int()
      let bits = cur.read_u8()
      if len > 0 && (bits < 1 || bits > 8) {
        raise InvalidBitBinaryTail(bits)
      }
      BitBinary(cur.read_bytes(len), bits)
    }
    116 => {
      let arity = cur.read_u32().reinterpret_as_int()
      let pairs : Array[(ErlTerm, ErlTerm)] = []
      for i = 0; i < arity; i = i + 1 {
        let k = decode_term_cursor(cur, dist_refs)
        let v = decode_term_cursor(cur, dist_refs)
        pairs.push((k, v))
      }
      Map(pairs)
    }
    88 => {
      let node = decode_atom_only(cur, dist_refs)
      let id = cur.read_u32()
      let ser = cur.read_u32()
      let cre = cur.read_u32()
      NewPid(node, id, ser, cre)
    }
    90 => {
      let len = cur.read_u16()
      let node = decode_atom_only(cur, dist_refs)
      let cre = cur.read_u32()
      let ids : Array[UInt] = []
      for i = 0; i < len; i = i + 1 {
        ids.push(cur.read_u32())
      }
      NewerReference(node, cre, ids)
    }
    113 => {
      let m = decode_atom_only(cur, dist_refs)
      let f = decode_atom_only(cur, dist_refs)
      let arity_tag = cur.read_u8()
      if arity_tag != 97 {
        raise UnsupportedTag(arity_tag)
      }
      let arity = cur.read_u8()
      Export(m, f, arity)
    }
    _ => raise UnsupportedTag(tag)
  }
}

///|
pub fn decode_etf(data : Bytes) -> ErlTerm raise EtfError {
  let cur : EtfCursor = { data, pos: 0 }
  let magic = cur.read_u8()
  if magic != 131 {
    raise InvalidMagic(magic)
  }
  decode_term_cursor(cur, [])
}

///|
pub fn decode_dist_etf(
  cache : AtomCache,
  data : Bytes,
) -> (ErlTerm, ErlTerm?) raise EtfError {
  let cur : EtfCursor = { data, pos: 0 }
  let magic = cur.read_u8()
  if magic != 131 {
    raise InvalidMagic(magic)
  }
  let hdr_tag = cur.read_u8()
  if hdr_tag != 68 {
    raise UnsupportedTag(hdr_tag)
  }
  let nrefs = cur.read_u8()
  let dist_refs : Array[String] = []
  if nrefs > 0 {
    let flag_bytes = (nrefs + 1) / 2 + 1
    let flags : Array[Int] = []
    for i = 0; i < flag_bytes; i = i + 1 {
      flags.push(cur.read_u8())
    }
    for i = 0; i < nrefs; i = i + 1 {
      let b = flags[i / 2]
      let nibble = if (i % 2) == 0 { b & 0x0F } else { (b >> 4) & 0x0F }
      let is_new = (nibble & 0x08) != 0
      let seg = nibble & 0x07
      let internal = cur.read_u8()
      let global_slot = (seg << 8) | internal
      if is_new {
        let len = cur.read_u8()
        let atom = utf8_to_string(cur.data, cur.pos, len)
        cur.pos += len
        cache.apply_slot(global_slot, atom)
        dist_refs.push(atom)
      } else {
        let atom = cache.lookup_slot(global_slot)
        dist_refs.push(atom)
      }
    }
  }
  let ctrl = decode_term_cursor(cur, dist_refs)
  let payload = if cur.pos < cur.data.length() {
    Some(decode_term_cursor(cur, dist_refs))
  } else {
    None
  }
  (ctrl, payload)
}
