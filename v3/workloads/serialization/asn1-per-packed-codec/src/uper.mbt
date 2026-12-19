///|
/// Minimum bit width to represent `range` distinct values (ceil(log2(range))).
pub fn bit_width_u64(range : UInt64) -> Int {
  if range <= 1UL {
    return 0
  }
  let mut v = range - 1UL
  let mut bits = 0
  while v > 0UL {
    bits += 1
    v = v >> 1
  }
  bits
}

///|
pub fn bit_width_bigint(range : @bigint.BigInt) -> Int {
  let one = @bigint.BigInt::from_int(1)
  if range <= one {
    return 0
  }
  let mut v = range - one
  let zero = @bigint.BigInt::from_int(0)
  let mut bits = 0
  while v > zero {
    bits += 1
    v = v >> 1
  }
  bits
}

///|
/// ITU-T X.691 Section 11.6: Normally small non-negative whole number.
fn encode_normally_small_nonneg(
  w : BitWriter,
  n : Int,
) -> Unit raise PerError {
  if n < 0 {
    raise InvalidValue("negative index in normally_small_nonneg")
  }
  if n < 64 {
    w.write_bit(0)
    w.write_bits_u64(n.to_uint64(), 6)
  } else {
    w.write_bit(1)
    encode_semi_constrained_int(w, n.to_int64(), 0L)
  }
}

///|
fn decode_normally_small_nonneg(r : BitReader) -> Int raise PerError {
  let flag = r.read_bit()
  if flag == 0 {
    r.read_bits_u64(6).to_int()
  } else {
    decode_semi_constrained_int(r, 0L).to_int()
  }
}

///|
/// Minimum number of octets to encode an unsigned integer `v` (>= 1 octet).
fn min_uint_octets(v : UInt64) -> Int {
  let mut n = 1
  let mut tmp = v >> 8
  while tmp > 0UL {
    n += 1
    tmp = tmp >> 8
  }
  n
}

///|
/// Minimum number of octets for signed two's complement `v` (>= 1 octet).
fn min_sint_octets(v : Int64) -> Int {
  let mut n = 1
  while n < 8 {
    let shift = 8 * n - 1
    let min_v = -1L << shift
    let max_v = (1L << shift) - 1L
    if v >= min_v && v <= max_v {
      return n
    }
    n += 1
  }
  8
}

///|
/// ITU-T X.691 Section 11.9.3 / 11.9.4 unconstrained length determinant (non-fragmented up to 16383).
fn encode_unconstrained_length(w : BitWriter, len : Int) -> Unit raise PerError {
  if len < 0 || len >= 16384 {
    raise InvalidValue("unfragmented length out of range")
  }
  if len < 128 {
    w.write_bit(0)
    w.write_bits_u64(len.to_uint64(), 7)
  } else {
    w.write_bits_u64(2UL, 2) // 10
    w.write_bits_u64(len.to_uint64(), 14)
  }
}

///|
fn decode_unconstrained_length(r : BitReader) -> (Int, Bool) raise PerError {
  let b0 = r.read_bit()
  if b0 == 0 {
    (r.read_bits_u64(7).to_int(), false)
  } else {
    let b1 = r.read_bit()
    if b1 == 0 {
      (r.read_bits_u64(14).to_int(), false)
    } else {
      let mult = r.read_bits_u64(6).to_int()
      if mult < 1 || mult > 4 {
        raise InvalidValue("invalid fragmented length multiplier")
      }
      (mult * 16384, true)
    }
  }
}

///|
fn encode_semi_constrained_int(
  w : BitWriter,
  val : Int64,
  lb : Int64,
) -> Unit raise PerError {
  if val < lb {
    raise InvalidValue("semi-constrained integer below lower bound")
  }
  let offset = (val - lb).reinterpret_as_uint64()
  let noct = min_uint_octets(offset)
  encode_unconstrained_length(w, noct)
  w.write_bits_u64(offset, noct * 8)
}

///|
fn decode_semi_constrained_int(
  r : BitReader,
  lb : Int64,
) -> Int64 raise PerError {
  let (noct, frag) = decode_unconstrained_length(r)
  if frag || noct < 1 || noct > 8 {
    raise InvalidValue("invalid semi-constrained integer octet count")
  }
  let offset = r.read_bits_u64(noct * 8)
  lb + offset.reinterpret_as_int64()
}

///|
fn encode_unconstrained_int(w : BitWriter, val : Int64) -> Unit raise PerError {
  let noct = min_sint_octets(val)
  encode_unconstrained_length(w, noct)
  let mask = if noct == 8 { 0xFFFFFFFFFFFFFFFFUL } else { (1UL << (noct * 8)) - 1UL }
  w.write_bits_u64(val.reinterpret_as_uint64() & mask, noct * 8)
}

///|
fn decode_unconstrained_int(r : BitReader) -> Int64 raise PerError {
  let (noct, frag) = decode_unconstrained_length(r)
  if frag || noct < 1 || noct > 8 {
    raise InvalidValue("invalid unconstrained integer octet count")
  }
  let raw = r.read_bits_u64(noct * 8)
  if noct == 8 {
    raw.reinterpret_as_int64()
  } else {
    let sign_bit = 1UL << (noct * 8 - 1)
    if (raw & sign_bit) != 0UL {
      let ext_mask = 0xFFFFFFFFFFFFFFFFUL << (noct * 8)
      (raw | ext_mask).reinterpret_as_int64()
    } else {
      raw.reinterpret_as_int64()
    }
  }
}

///|
fn encode_constrained_int(
  w : BitWriter,
  val : Int64,
  lb : Int64,
  ub : Int64,
  ext : Bool,
) -> Unit raise PerError {
  let in_root = val >= lb && val <= ub
  if ext {
    if not(in_root) {
      w.write_bit(1)
      encode_unconstrained_int(w, val)
      return
    }
    w.write_bit(0)
  } else if not(in_root) {
    raise InvalidValue("constrained integer out of root range")
  }

  let big_lb = @bigint.BigInt::from_int64(lb)
  let big_ub = @bigint.BigInt::from_int64(ub)
  let big_val = @bigint.BigInt::from_int64(val)
  let one = @bigint.BigInt::from_int(1)
  let range = big_ub - big_lb + one
  let nbits = bit_width_bigint(range)
  if nbits > 0 {
    let offset = big_val - big_lb
    w.write_bits_bigint(offset, nbits)
  }
}

///|
fn decode_constrained_int(
  r : BitReader,
  lb : Int64,
  ub : Int64,
  ext : Bool,
) -> Int64 raise PerError {
  if ext {
    let ext_bit = r.read_bit()
    if ext_bit == 1 {
      return decode_unconstrained_int(r)
    }
  }
  let big_lb = @bigint.BigInt::from_int64(lb)
  let big_ub = @bigint.BigInt::from_int64(ub)
  let one = @bigint.BigInt::from_int(1)
  let range = big_ub - big_lb + one
  let nbits = bit_width_bigint(range)
  if nbits == 0 {
    return lb
  }
  let offset = r.read_bits_bigint(nbits)
  if offset >= range {
    raise InvalidValue("decoded integer exceeds constrained range")
  }
  (big_lb + offset).to_int64()
}

///|
/// Encode length determinant for constrained or unconstrained size.
/// Returns true if caller should handle fragmentation (> 16383 unconstrained), false if written inline.
fn encode_length_determinant(
  w : BitWriter,
  len : Int,
  sc : SizeConstraint,
) -> Bool raise PerError {
  match sc {
    Fixed(n) => {
      if len != n {
        raise InvalidValue("fixed size mismatch")
      }
      false
    }
    Range(lb, ub, ext) => {
      let in_root = len >= lb && len <= ub
      if ext {
        if not(in_root) {
          w.write_bit(1)
          if len >= 16384 {
            return true
          }
          encode_unconstrained_length(w, len)
          return false
        }
        w.write_bit(0)
      } else if not(in_root) {
        raise InvalidValue("size out of constrained range")
      }
      if ub >= 65536 {
        if len >= 16384 {
          return true
        }
        encode_unconstrained_length(w, len)
        return false
      }
      let nbits = bit_width_u64((ub - lb + 1).to_uint64())
      if nbits > 0 {
        w.write_bits_u64((len - lb).to_uint64(), nbits)
      }
      false
    }
    Unconstrained => {
      if len >= 16384 {
        return true
      }
      encode_unconstrained_length(w, len)
      false
    }
  }
}

///|
fn decode_length_determinant(
  r : BitReader,
  sc : SizeConstraint,
) -> (Int, Bool) raise PerError {
  match sc {
    Fixed(n) => (n, false)
    Range(lb, ub, ext) => {
      if ext {
        if r.read_bit() == 1 {
          return decode_unconstrained_length(r)
        }
      }
      if ub >= 65536 {
        return decode_unconstrained_length(r)
      }
      let nbits = bit_width_u64((ub - lb + 1).to_uint64())
      let off = if nbits == 0 { 0 } else { r.read_bits_u64(nbits).to_int() }
      let len = lb + off
      if len > ub {
        raise InvalidValue("decoded length exceeds upper bound")
      }
      (len, false)
    }
    Unconstrained => decode_unconstrained_length(r)
  }
}

///|
fn encode_open_type(
  w : BitWriter,
  inner_bytes : Bytes,
) -> Unit raise PerError {
  let len = inner_bytes.length()
  if len < 16384 {
    encode_unconstrained_length(w, len)
    w.write_bytes_unaligned(inner_bytes)
  } else {
    encode_fragmented_bytes(w, inner_bytes)
  }
}

///|
fn decode_open_type(r : BitReader) -> Bytes raise PerError {
  decode_fragmented_bytes(r)
}

///|
fn encode_fragmented_bytes(w : BitWriter, data : Bytes) -> Unit raise PerError {
  let total = data.length()
  let mut pos = 0
  while total - pos >= 16384 {
    let rem = total - pos
    let mult = if rem >= 65536 {
      4
    } else if rem >= 49152 {
      3
    } else if rem >= 32768 {
      2
    } else {
      1
    }
    let chunk = mult * 16384
    w.write_bits_u64(3UL, 2) // 11
    w.write_bits_u64(mult.to_uint64(), 6)
    for i = 0; i < chunk; i = i + 1 {
      w.write_byte_unaligned(data[pos + i])
    }
    pos += chunk
  }
  let rem = total - pos
  encode_unconstrained_length(w, rem)
  for i = 0; i < rem; i = i + 1 {
    w.write_byte_unaligned(data[pos + i])
  }
}

///|
fn decode_fragmented_bytes(r : BitReader) -> Bytes raise PerError {
  let out = @buffer.new()
  while true {
    let (len, more) = decode_unconstrained_length(r)
    let chunk = r.read_bytes_unaligned(len)
    out.write_bytes(chunk)
    if not(more) {
      break
    }
  }
  out.to_bytes()
}

///|
fn numeric_char_to_idx(code : Int) -> Int raise PerError {
  if code == 32 {
    0
  } else if code >= 48 && code <= 57 {
    code - 47
  } else {
    raise InvalidValue("invalid NumericString character")
  }
}

///|
fn numeric_idx_to_char(idx : Int) -> Char raise PerError {
  if idx == 0 {
    ' '
  } else if idx >= 1 && idx <= 10 {
    Int::unsafe_to_char(47 + idx)
  } else {
    raise InvalidValue("invalid NumericString index")
  }
}

///|
pub fn encode_uper_to_writer(
  w : BitWriter,
  schema : SchemaNode,
  val : AsnValue,
) -> Unit raise PerError {
  match (schema, val) {
    (SBool, VBool(b)) => w.write_bit(if b { 1 } else { 0 })
    (SNull, VNull) => ()
    (SInt(c), VInt(v)) =>
      match c {
        Constrained(lb, ub, ext) => encode_constrained_int(w, v, lb, ub, ext)
        SemiConstrained(lb, ext) => {
          if ext {
            if v < lb {
              w.write_bit(1)
              encode_unconstrained_int(w, v)
              return
            }
            w.write_bit(0)
          }
          encode_semi_constrained_int(w, v, lb)
        }
        Unconstrained => encode_unconstrained_int(w, v)
      }
    (SEnum(root_cnt, ext_cnt, ext), VEnum(idx)) => {
      if idx < 0 {
        raise InvalidValue("negative enum index")
      }
      if ext {
        if idx < root_cnt {
          w.write_bit(0)
          let nbits = bit_width_u64(root_cnt.to_uint64())
          if nbits > 0 {
            w.write_bits_u64(idx.to_uint64(), nbits)
          }
        } else {
          let eidx = idx - root_cnt
          if eidx >= ext_cnt {
            raise InvalidValue("enum extension index out of range")
          }
          w.write_bit(1)
          encode_normally_small_nonneg(w, eidx)
        }
      } else {
        if idx >= root_cnt {
          raise InvalidValue("enum index out of range")
        }
        let nbits = bit_width_u64(root_cnt.to_uint64())
        if nbits > 0 {
          w.write_bits_u64(idx.to_uint64(), nbits)
        }
      }
    }
    (SIA5String(sc), VStr(s)) => {
      let n = s.length()
      let frag = encode_length_determinant(w, n, sc)
      if frag {
        raise InvalidValue("fragmented IA5String unsupported")
      }
      for i = 0; i < n; i = i + 1 {
        let code = s[i].to_int()
        if code < 0 || code > 127 {
          raise InvalidValue("non-IA5 character")
        }
        w.write_bits_u64(code.to_uint64(), 7)
      }
    }
    (SNumericString(sc), VStr(s)) => {
      let n = s.length()
      let frag = encode_length_determinant(w, n, sc)
      if frag {
        raise InvalidValue("fragmented NumericString unsupported")
      }
      for i = 0; i < n; i = i + 1 {
        let idx = numeric_char_to_idx(s[i].to_int())
        w.write_bits_u64(idx.to_uint64(), 4)
      }
    }
    (SBitString(sc), VBits(bytes, bit_len)) => {
      let frag = encode_length_determinant(w, bit_len, sc)
      if frag {
        raise InvalidValue("fragmented BitString unsupported")
      }
      w.write_bit_string_unaligned(bytes, bit_len)
    }
    (SOctetString(sc), VOctets(bytes)) => {
      let frag = encode_length_determinant(w, bytes.length(), sc)
      if frag {
        encode_fragmented_bytes(w, bytes)
      } else {
        w.write_bytes_unaligned(bytes)
      }
    }
    (SSequence(fields, ext), VSeq(vals)) => {
      if fields.length() != vals.length() {
        raise SchemaMismatch("sequence field count mismatch")
      }
      let root_opt_indices : Array[Int] = []
      let root_indices : Array[Int] = []
      let ext_indices : Array[Int] = []
      for i = 0; i < fields.length(); i = i + 1 {
        if fields[i].is_ext {
          ext_indices.push(i)
        } else {
          root_indices.push(i)
          if fields[i].optional {
            root_opt_indices.push(i)
          }
        }
      }
      let mut any_ext = false
      for i = 0; i < ext_indices.length(); i = i + 1 {
        match vals[ext_indices[i]] {
          Some(_) => any_ext = true
          None => ()
        }
      }
      if ext {
        w.write_bit(if any_ext { 1 } else { 0 })
      } else if any_ext {
        raise SchemaMismatch("extension value in non-extensible sequence")
      }
      // Root optional preamble bitmap
      for i = 0; i < root_opt_indices.length(); i = i + 1 {
        let fi = root_opt_indices[i]
        match vals[fi] {
          Some(_) => w.write_bit(1)
          None => w.write_bit(0)
        }
      }
      // Root fields
      for i = 0; i < root_indices.length(); i = i + 1 {
        let fi = root_indices[i]
        match vals[fi] {
          Some(v) => encode_uper_to_writer(w, fields[fi].schema, v)
          None =>
            if not(fields[fi].optional) {
              raise SchemaMismatch("missing mandatory root field")
            }
        }
      }
      // Extension additions bitmap + open-type wrapped values
      if ext && any_ext {
        encode_normally_small_nonneg(w, ext_indices.length() - 1)
        for i = 0; i < ext_indices.length(); i = i + 1 {
          let fi = ext_indices[i]
          match vals[fi] {
            Some(_) => w.write_bit(1)
            None => w.write_bit(0)
          }
        }
        for i = 0; i < ext_indices.length(); i = i + 1 {
          let fi = ext_indices[i]
          match vals[fi] {
            Some(v) => {
              let sub_w = BitWriter::new()
              encode_uper_to_writer(sub_w, fields[fi].schema, v)
              let (sub_bytes, _) = sub_w.finish_bytes()
              let padded = if sub_bytes.length() == 0 {
                b"\x00"
              } else {
                sub_bytes
              }
              encode_open_type(w, padded)
            }
            None => ()
          }
        }
      }
    }
    (SSequenceOf(elem_schema, sc), VSeqOf(items)) => {
      let frag = encode_length_determinant(w, items.length(), sc)
      if frag {
        raise InvalidValue("fragmented SEQUENCE OF unsupported")
      }
      for i = 0; i < items.length(); i = i + 1 {
        encode_uper_to_writer(w, elem_schema, items[i])
      }
    }
    (SChoice(alts, ext), VChoice(idx, inner)) => {
      if idx < 0 || idx >= alts.length() {
        raise InvalidValue("choice index out of bounds")
      }
      let mut root_cnt = 0
      let mut root_pos = -1
      let mut ext_pos = -1
      for i = 0; i < alts.length(); i = i + 1 {
        if alts[i].is_ext {
          if i == idx {
            ext_pos = i - root_cnt
          }
        } else {
          if i == idx {
            root_pos = root_cnt
          }
          root_cnt += 1
        }
      }
      if alts[idx].is_ext {
        if not(ext) {
          raise SchemaMismatch("extension alternative in non-extensible choice")
        }
        w.write_bit(1)
        encode_normally_small_nonneg(w, ext_pos)
        let sub_w = BitWriter::new()
        encode_uper_to_writer(sub_w, alts[idx].schema, inner)
        let (sub_bytes, _) = sub_w.finish_bytes()
        let padded = if sub_bytes.length() == 0 { b"\x00" } else { sub_bytes }
        encode_open_type(w, padded)
      } else {
        if ext {
          w.write_bit(0)
        }
        let nbits = bit_width_u64(root_cnt.to_uint64())
        if nbits > 0 {
          w.write_bits_u64(root_pos.to_uint64(), nbits)
        }
        encode_uper_to_writer(w, alts[idx].schema, inner)
      }
    }
    _ => raise SchemaMismatch("value does not match schema node")
  }
}

///|
pub fn encode_uper(
  schema : SchemaNode,
  val : AsnValue,
) -> (Bytes, Int) raise PerError {
  let w = BitWriter::new()
  encode_uper_to_writer(w, schema, val)
  w.finish_bytes()
}

///|
pub fn decode_uper_from_reader(
  r : BitReader,
  schema : SchemaNode,
) -> AsnValue raise PerError {
  match schema {
    SBool => VBool(r.read_bit() != 0)
    SNull => VNull
    SInt(c) =>
      match c {
        Constrained(lb, ub, ext) => VInt(decode_constrained_int(r, lb, ub, ext))
        SemiConstrained(lb, ext) => {
          if ext && r.read_bit() == 1 {
            VInt(decode_unconstrained_int(r))
          } else {
            VInt(decode_semi_constrained_int(r, lb))
          }
        }
        Unconstrained => VInt(decode_unconstrained_int(r))
      }
    SEnum(root_cnt, ext_cnt, ext) => {
      if ext && r.read_bit() == 1 {
        let eidx = decode_normally_small_nonneg(r)
        if eidx >= ext_cnt {
          raise InvalidValue("unknown enum extension")
        }
        VEnum(root_cnt + eidx)
      } else {
        let nbits = bit_width_u64(root_cnt.to_uint64())
        let idx = if nbits == 0 { 0 } else { r.read_bits_u64(nbits).to_int() }
        if idx >= root_cnt {
          raise InvalidValue("enum index out of range")
        }
        VEnum(idx)
      }
    }
    SIA5String(sc) => {
      let (len, frag) = decode_length_determinant(r, sc)
      if frag {
        raise InvalidValue("fragmented IA5String unsupported")
      }
      let sb = StringBuilder::new()
      for i = 0; i < len; i = i + 1 {
        let code = r.read_bits_u64(7).to_int()
        sb.write_char(Int::unsafe_to_char(code))
      }
      VStr(sb.to_string())
    }
    SNumericString(sc) => {
      let (len, frag) = decode_length_determinant(r, sc)
      if frag {
        raise InvalidValue("fragmented NumericString unsupported")
      }
      let sb = StringBuilder::new()
      for i = 0; i < len; i = i + 1 {
        let idx = r.read_bits_u64(4).to_int()
        sb.write_char(numeric_idx_to_char(idx))
      }
      VStr(sb.to_string())
    }
    SBitString(sc) => {
      let (blen, frag) = decode_length_determinant(r, sc)
      if frag {
        raise InvalidValue("fragmented BitString unsupported")
      }
      let bytes = r.read_bit_string_unaligned(blen)
      VBits(bytes, blen)
    }
    SOctetString(sc) => {
      let (len, frag) = decode_length_determinant(r, sc)
      if frag {
        let out = @buffer.new()
        let first = r.read_bytes_unaligned(len)
        out.write_bytes(first)
        out.write_bytes(decode_fragmented_bytes(r))
        VOctets(out.to_bytes())
      } else {
        VOctets(r.read_bytes_unaligned(len))
      }
    }
    SSequence(fields, ext) => {
      let has_ext = if ext { r.read_bit() == 1 } else { false }
      let root_indices : Array[Int] = []
      let ext_indices : Array[Int] = []
      let root_opt_present : Array[Bool] = Array::make(fields.length(), true)
      for i = 0; i < fields.length(); i = i + 1 {
        if fields[i].is_ext {
          ext_indices.push(i)
        } else {
          root_indices.push(i)
          if fields[i].optional {
            root_opt_present[i] = r.read_bit() == 1
          }
        }
      }
      let out : Array[AsnValue?] = Array::make(fields.length(), None)
      for i = 0; i < root_indices.length(); i = i + 1 {
        let fi = root_indices[i]
        if root_opt_present[fi] {
          out[fi] = Some(decode_uper_from_reader(r, fields[fi].schema))
        }
      }
      if has_ext {
        let ext_len = decode_normally_small_nonneg(r) + 1
        let ext_present : Array[Bool] = Array::make(ext_len, false)
        for i = 0; i < ext_len; i = i + 1 {
          ext_present[i] = r.read_bit() == 1
        }
        for i = 0; i < ext_len; i = i + 1 {
          if ext_present[i] {
            let sub_bytes = decode_open_type(r)
            if i < ext_indices.length() {
              let fi = ext_indices[i]
              let sub_r = BitReader::new(sub_bytes)
              out[fi] = Some(decode_uper_from_reader(sub_r, fields[fi].schema))
            }
          }
        }
      }
      VSeq(out)
    }
    SSequenceOf(elem_schema, sc) => {
      let (len, frag) = decode_length_determinant(r, sc)
      if frag {
        raise InvalidValue("fragmented SEQUENCE OF unsupported")
      }
      let items : Array[AsnValue] = []
      for i = 0; i < len; i = i + 1 {
        items.push(decode_uper_from_reader(r, elem_schema))
      }
      VSeqOf(items)
    }
    SChoice(alts, ext) => {
      let is_ext = if ext { r.read_bit() == 1 } else { false }
      let root_map : Array[Int] = []
      let ext_map : Array[Int] = []
      for i = 0; i < alts.length(); i = i + 1 {
        if alts[i].is_ext {
          ext_map.push(i)
        } else {
          root_map.push(i)
        }
      }
      if is_ext {
        let eidx = decode_normally_small_nonneg(r)
        let sub_bytes = decode_open_type(r)
        if eidx >= ext_map.length() {
          raise InvalidValue("unknown choice extension")
        }
        let real_idx = ext_map[eidx]
        let sub_r = BitReader::new(sub_bytes)
        let inner = decode_uper_from_reader(sub_r, alts[real_idx].schema)
        VChoice(real_idx, inner)
      } else {
        let nbits = bit_width_u64(root_map.length().to_uint64())
        let ridx = if nbits == 0 { 0 } else { r.read_bits_u64(nbits).to_int() }
        if ridx >= root_map.length() {
          raise InvalidValue("choice root index out of range")
        }
        let real_idx = root_map[ridx]
        let inner = decode_uper_from_reader(r, alts[real_idx].schema)
        VChoice(real_idx, inner)
      }
    }
  }
}

///|
pub fn decode_uper(
  bytes : Bytes,
  schema : SchemaNode,
) -> AsnValue raise PerError {
  let r = BitReader::new(bytes)
  decode_uper_from_reader(r, schema)
}
