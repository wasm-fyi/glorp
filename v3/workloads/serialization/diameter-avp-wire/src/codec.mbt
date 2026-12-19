///|
fn write_u24_be(buf : Buffer, val : Int) -> Unit {
  buf.write_byte(((val >> 16) & 0xFF).to_byte())
  buf.write_byte(((val >> 8) & 0xFF).to_byte())
  buf.write_byte((val & 0xFF).to_byte())
}

///|
fn write_u32_be(buf : Buffer, val : UInt) -> Unit {
  buf.write_uint_be(val)
}

///|
fn write_u64_be(buf : Buffer, val : UInt64) -> Unit {
  buf.write_uint64_be(val)
}

///|
fn read_u16_be(data : Bytes, off : Int) -> Int raise DiameterError {
  if off + 2 > data.length() {
    raise TruncatedPacket
  }
  (data[off].to_int() << 8) | data[off + 1].to_int()
}

///|
fn read_u24_be(data : Bytes, off : Int) -> Int raise DiameterError {
  if off + 3 > data.length() {
    raise TruncatedPacket
  }
  (data[off].to_int() << 16) |
  (data[off + 1].to_int() << 8) |
  data[off + 2].to_int()
}

///|
fn read_u32_be(data : Bytes, off : Int) -> UInt raise DiameterError {
  if off + 4 > data.length() {
    raise TruncatedPacket
  }
  (data[off].to_uint() << 24) |
  (data[off + 1].to_uint() << 16) |
  (data[off + 2].to_uint() << 8) |
  data[off + 3].to_uint()
}

///|
fn read_u64_be(data : Bytes, off : Int) -> UInt64 raise DiameterError {
  if off + 8 > data.length() {
    raise TruncatedPacket
  }
  (read_u32_be(data, off).to_uint64() << 32) |
  read_u32_be(data, off + 4).to_uint64()
}

///|
fn encode_avp_payload(val : AvpValue) -> Bytes {
  let buf = Buffer()
  match val {
    OctetString(b) => buf.write_bytesview(b[:])
    Integer32(v) => write_u32_be(buf, v.reinterpret_as_uint())
    Integer64(v) => write_u64_be(buf, v.reinterpret_as_uint64())
    Unsigned32(v) => write_u32_be(buf, v)
    Unsigned64(v) => write_u64_be(buf, v)
    Float32(v) => write_u32_be(buf, v.reinterpret_as_uint())
    Float64(v) => write_u64_be(buf, v.reinterpret_as_uint64())
    DiameterIdentity(s) =>
      for i = 0; i < s.length(); i = i + 1 {
        buf.write_byte((s[i].to_int() & 0x7F).to_byte())
      }
    Address(fam, addr) => {
      buf.write_byte(((fam >> 8) & 0xFF).to_byte())
      buf.write_byte((fam & 0xFF).to_byte())
      buf.write_bytesview(addr[:])
    }
    Time(t) => write_u32_be(buf, t)
    Grouped(children) =>
      for i = 0; i < children.length(); i = i + 1 {
        encode_avp_into(buf, children[i])
      }
  }
  buf.to_bytes()
}

///|
fn encode_avp_into(buf : Buffer, avp : Avp) -> Unit {
  let payload = encode_avp_payload(avp.value)
  let has_vendor = (avp.flags & 0x80) != 0
  let hdr_len = if has_vendor { 12 } else { 8 }
  let total_len = hdr_len + payload.length()
  write_u32_be(buf, avp.code)
  buf.write_byte((avp.flags & 0xE0).to_byte())
  write_u24_be(buf, total_len)
  if has_vendor {
    let vid = match avp.vendor_id {
      Some(v) => v
      None => 0U
    }
    write_u32_be(buf, vid)
  }
  buf.write_bytesview(payload[:])
  let pad = (4 - (total_len % 4)) % 4
  for i = 0; i < pad; i = i + 1 {
    buf.write_byte(b'\x00')
  }
}

///|
pub fn encode_diameter_message(
  msg : DiameterMessage,
) -> Bytes raise DiameterError {
  let h = msg.header
  if h.version != 1 {
    raise InvalidVersion(h.version)
  }
  if (h.flags & 0x0F) != 0 || ((h.flags & 0x80) != 0 && (h.flags & 0x20) != 0) {
    raise InvalidHeaderFlags(h.flags)
  }
  let body = Buffer()
  for i = 0; i < msg.avps.length(); i = i + 1 {
    encode_avp_into(body, msg.avps[i])
  }
  let body_bytes = body.to_bytes()
  let total_len = 20 + body_bytes.length()
  let out = Buffer(size_hint=total_len)
  out.write_byte(h.version.to_byte())
  write_u24_be(out, total_len)
  out.write_byte((h.flags & 0xF0).to_byte())
  write_u24_be(out, h.cmd_code)
  write_u32_be(out, h.app_id)
  write_u32_be(out, h.hop_by_hop)
  write_u32_be(out, h.end_to_end)
  out.write_bytesview(body_bytes[:])
  out.to_bytes()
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
fn decode_avp_value(
  kind : AvpKind,
  payload : Bytes,
  dict : @hashmap.HashMap[UInt64, AvpSpec],
) -> AvpValue raise DiameterError {
  match kind {
    KOctetString => OctetString(payload)
    KInteger32 => {
      if payload.length() != 4 {
        raise TypeDecodeError("Integer32 length != 4")
      }
      Integer32(read_u32_be(payload, 0).reinterpret_as_int())
    }
    KInteger64 => {
      if payload.length() != 8 {
        raise TypeDecodeError("Integer64 length != 8")
      }
      Integer64(read_u64_be(payload, 0).reinterpret_as_int64())
    }
    KUnsigned32 => {
      if payload.length() != 4 {
        raise TypeDecodeError("Unsigned32 length != 4")
      }
      Unsigned32(read_u32_be(payload, 0))
    }
    KUnsigned64 => {
      if payload.length() != 8 {
        raise TypeDecodeError("Unsigned64 length != 8")
      }
      Unsigned64(read_u64_be(payload, 0))
    }
    KFloat32 => {
      if payload.length() != 4 {
        raise TypeDecodeError("Float32 length != 4")
      }
      Float32(Float::reinterpret_from_uint(read_u32_be(payload, 0)))
    }
    KFloat64 => {
      if payload.length() != 8 {
        raise TypeDecodeError("Float64 length != 8")
      }
      Float64(read_u64_be(payload, 0).reinterpret_as_double())
    }
    KDiameterIdentity => {
      let sb = StringBuilder()
      for i = 0; i < payload.length(); i = i + 1 {
        let c = payload[i].to_int()
        if c == 0 || c > 127 {
          raise TypeDecodeError("invalid DiameterIdentity byte")
        }
        sb.write_char(Int::unsafe_to_char(c))
      }
      DiameterIdentity(sb.to_string())
    }
    KAddress => {
      if payload.length() < 2 {
        raise TypeDecodeError("Address length < 2")
      }
      let fam = read_u16_be(payload, 0)
      let addr = slice_bytes(payload, 2, payload.length())
      Address(fam, addr)
    }
    KTime => {
      if payload.length() != 4 {
        raise TypeDecodeError("Time length != 4")
      }
      Time(read_u32_be(payload, 0))
    }
    KGrouped => Grouped(decode_avp_list(payload, 0, payload.length(), dict))
  }
}

///|
fn decode_avp_list(
  data : Bytes,
  start : Int,
  end : Int,
  dict : @hashmap.HashMap[UInt64, AvpSpec],
) -> Array[Avp] raise DiameterError {
  let out : Array[Avp] = []
  let mut pos = start
  while pos < end {
    if pos + 8 > end {
      raise TruncatedPacket
    }
    let code = read_u32_be(data, pos)
    let flags = data[pos + 4].to_int()
    if (flags & 0x1F) != 0 {
      raise InvalidAvpFlags(flags)
    }
    let avp_len = read_u24_be(data, pos + 5)
    let has_vendor = (flags & 0x80) != 0
    let is_mandatory = (flags & 0x40) != 0
    let hdr_len = if has_vendor { 12 } else { 8 }
    if avp_len < hdr_len || pos + avp_len > end {
      raise InvalidAvpLength(avp_len)
    }
    let vendor_id : UInt? = if has_vendor {
      Some(read_u32_be(data, pos + 8))
    } else {
      None
    }
    let vid_val = match vendor_id {
      Some(v) => v
      None => 0U
    }
    let pad = (4 - (avp_len % 4)) % 4
    if pos + avp_len + pad > end {
      raise TruncatedPacket
    }
    for p = 0; p < pad; p = p + 1 {
      if data[pos + avp_len + p] != b'\x00' {
        raise NonZeroPadding
      }
    }
    let payload = slice_bytes(data, pos + hdr_len, pos + avp_len)
    let val = match dict.get(avp_dict_key(vid_val, code)) {
      Some(spec) => {
        if spec.must_vendor && !has_vendor {
          raise MissingVendorId(code)
        }
        if !spec.must_vendor && has_vendor {
          raise UnexpectedVendorId(code)
        }
        match spec.mandatory {
          MustNot =>
            if is_mandatory {
              raise InvalidAvpFlags(flags)
            }
          _ => ()
        }
        decode_avp_value(spec.kind, payload, dict)
      }
      None => {
        if is_mandatory {
          raise UnsupportedMandatoryAvp(code, vid_val)
        }
        OctetString(payload)
      }
    }
    out.push({ code, flags, vendor_id, value: val })
    pos += avp_len + pad
  }
  out
}

///|
pub fn decode_diameter_message(
  data : Bytes,
  dict : @hashmap.HashMap[UInt64, AvpSpec],
) -> DiameterMessage raise DiameterError {
  if data.length() < 20 {
    raise TruncatedPacket
  }
  let version = data[0].to_int()
  if version != 1 {
    raise InvalidVersion(version)
  }
  let msg_len = read_u24_be(data, 1)
  if msg_len < 20 || (msg_len % 4) != 0 || msg_len > data.length() {
    raise InvalidMessageLength(msg_len)
  }
  let flags = data[4].to_int()
  if (flags & 0x0F) != 0 || ((flags & 0x80) != 0 && (flags & 0x20) != 0) {
    raise InvalidHeaderFlags(flags)
  }
  let cmd_code = read_u24_be(data, 5)
  let app_id = read_u32_be(data, 8)
  let hop_by_hop = read_u32_be(data, 12)
  let end_to_end = read_u32_be(data, 16)
  let avps = decode_avp_list(data, 20, msg_len, dict)
  {
    header: { version, flags, cmd_code, app_id, hop_by_hop, end_to_end },
    avps,
  }
}
