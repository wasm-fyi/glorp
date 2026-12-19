///|
/// RFC 9114 HTTP/3 Frame AST (WasmGC algebraic types), RFC 9218 Priority Update,
/// and incremental streaming frame parser/serializer.

pub const FRAME_DATA : UInt64 = 0x00UL
pub const FRAME_HEADERS : UInt64 = 0x01UL
pub const FRAME_CANCEL_PUSH : UInt64 = 0x03UL
pub const FRAME_SETTINGS : UInt64 = 0x04UL
pub const FRAME_PUSH_PROMISE : UInt64 = 0x05UL
pub const FRAME_GOAWAY : UInt64 = 0x07UL
pub const FRAME_MAX_PUSH_ID : UInt64 = 0x0dUL
pub const FRAME_PRIORITY_UPDATE_REQ : UInt64 = 0x0f0700UL
pub const FRAME_PRIORITY_UPDATE_PUSH : UInt64 = 0x0f0701UL

///|
pub const SETTING_QPACK_MAX_TABLE_CAPACITY : UInt64 = 0x01UL
pub const SETTING_MAX_FIELD_SECTION_SIZE : UInt64 = 0x06UL
pub const SETTING_QPACK_BLOCKED_STREAMS : UInt64 = 0x07UL
pub const SETTING_ENABLE_CONNECT_PROTOCOL : UInt64 = 0x08UL
pub const SETTING_H3_DATAGRAM : UInt64 = 0x33UL

///|
pub const UNI_CONTROL : UInt64 = 0x00UL
pub const UNI_PUSH : UInt64 = 0x01UL
pub const UNI_QPACK_ENCODER : UInt64 = 0x02UL
pub const UNI_QPACK_DECODER : UInt64 = 0x03UL

///|
pub enum H3ErrorCode {
  H3NoError
  H3GeneralProtocolError
  H3InternalError
  H3StreamCreationError
  H3ClosedCriticalStream
  H3FrameUnexpected
  H3FrameError
  H3ExcessiveLoad
  H3IdError
  H3SettingsError
  H3MissingSettings
  H3RequestRejected
  H3RequestCancelled
  H3MessageError
  QpackDecompressionFailed
  QpackEncoderStreamError
  QpackDecoderStreamError
}

///|
pub fn H3ErrorCode::to_wire(self : H3ErrorCode) -> UInt64 {
  match self {
    H3NoError => 0x0100UL
    H3GeneralProtocolError => 0x0101UL
    H3InternalError => 0x0102UL
    H3StreamCreationError => 0x0103UL
    H3ClosedCriticalStream => 0x0104UL
    H3FrameUnexpected => 0x0105UL
    H3FrameError => 0x0106UL
    H3ExcessiveLoad => 0x0107UL
    H3IdError => 0x0108UL
    H3SettingsError => 0x0109UL
    H3MissingSettings => 0x010aUL
    H3RequestRejected => 0x010bUL
    H3RequestCancelled => 0x010cUL
    H3MessageError => 0x010eUL
    QpackDecompressionFailed => 0x0200UL
    QpackEncoderStreamError => 0x0201UL
    QpackDecoderStreamError => 0x0202UL
  }
}

///|
pub struct SettingPair {
  id : UInt64
  value : UInt64
}

///|
pub struct H3Settings {
  mut qpack_max_table_capacity : Int
  mut max_field_section_size : Int
  mut qpack_blocked_streams : Int
  mut enable_connect_protocol : Bool
  mut h3_datagram : Bool
  mut received : Bool
}

///|
pub fn H3Settings::default() -> H3Settings {
  {
    qpack_max_table_capacity: 4096,
    max_field_section_size: 65536,
    qpack_blocked_streams: 16,
    enable_connect_protocol: false,
    h3_datagram: false,
    received: false,
  }
}

///|
/// RFC 9218 Extensible Priority parameters.
pub struct H3Priority {
  mut urgency : Int // 0 (highest) .. 7 (lowest), default 3
  mut incremental : Bool
}

///|
pub fn H3Priority::default() -> H3Priority {
  { urgency: 3, incremental: false }
}

///|
/// Parse RFC 9218 structured-field priority string (e.g. "u=1, i" or "u=5").
pub fn parse_priority_field(s : String) -> H3Priority {
  let p = H3Priority::default()
  let n = s.length()
  let mut i = 0
  while i < n {
    let ch = s[i].to_int()
    if ch == 117 && i + 2 < n && s[i + 1].to_int() == 61 {
      // 'u' '=' digit
      let d = s[i + 2].to_int() - 48
      if d >= 0 && d <= 7 {
        p.urgency = d
      }
      i = i + 3
    } else if ch == 105 {
      // 'i' flag (incremental = true unless followed by =?0)
      if i + 3 < n && s[i + 1].to_int() == 61 && s[i + 2].to_int() == 63 {
        p.incremental = s[i + 3].to_int() != 48
        i = i + 4
      } else {
        p.incremental = true
        i = i + 1
      }
    } else {
      i = i + 1
    }
  }
  p
}

///|
/// WasmGC Algebraic Frame AST for HTTP/3 (RFC 9114 + RFC 9218).
pub enum H3Frame {
  Data(Array[Byte])
  Headers(Array[Byte])
  CancelPush(UInt64)
  Settings(Array[SettingPair])
  PushPromise(UInt64, Array[Byte])
  GoAway(UInt64)
  MaxPushId(UInt64)
  PriorityUpdateRequest(UInt64, H3Priority)
  PriorityUpdatePush(UInt64, H3Priority)
  Grease(UInt64, Array[Byte])
  Unknown(UInt64, Array[Byte])
}

///|
pub fn H3Frame::frame_type_id(self : H3Frame) -> UInt64 {
  match self {
    Data(_) => FRAME_DATA
    Headers(_) => FRAME_HEADERS
    CancelPush(_) => FRAME_CANCEL_PUSH
    Settings(_) => FRAME_SETTINGS
    PushPromise(_, _) => FRAME_PUSH_PROMISE
    GoAway(_) => FRAME_GOAWAY
    MaxPushId(_) => FRAME_MAX_PUSH_ID
    PriorityUpdateRequest(_, _) => FRAME_PRIORITY_UPDATE_REQ
    PriorityUpdatePush(_, _) => FRAME_PRIORITY_UPDATE_PUSH
    Grease(ft, _) => ft
    Unknown(ft, _) => ft
  }
}

///|
/// Serialize an H3Frame to RFC 9114 wire bytes.
pub fn encode_h3_frame(frame : H3Frame) -> Array[Byte] {
  let payload : Array[Byte] = []
  let ftype = frame.frame_type_id()
  match frame {
    Data(d) =>
      for i = 0; i < d.length(); i = i + 1 {
        payload.push(d[i])
      }
    Headers(hb) =>
      for i = 0; i < hb.length(); i = i + 1 {
        payload.push(hb[i])
      }
    CancelPush(pid) => write_varint_arr(payload, pid)
    Settings(pairs) =>
      for i = 0; i < pairs.length(); i = i + 1 {
        write_varint_arr(payload, pairs[i].id)
        write_varint_arr(payload, pairs[i].value)
      }
    PushPromise(pid, hb) => {
      write_varint_arr(payload, pid)
      for i = 0; i < hb.length(); i = i + 1 {
        payload.push(hb[i])
      }
    }
    GoAway(id) => write_varint_arr(payload, id)
    MaxPushId(id) => write_varint_arr(payload, id)
    PriorityUpdateRequest(elem_id, prio) => {
      write_varint_arr(payload, elem_id)
      let pstr = if prio.incremental {
        "u=" + prio.urgency.to_string() + ", i"
      } else {
        "u=" + prio.urgency.to_string()
      }
      let bs = ascii_to_bytes(pstr)
      for i = 0; i < bs.length(); i = i + 1 {
        payload.push(bs[i])
      }
    }
    PriorityUpdatePush(elem_id, prio) => {
      write_varint_arr(payload, elem_id)
      let pstr = "u=" + prio.urgency.to_string()
      let bs = ascii_to_bytes(pstr)
      for i = 0; i < bs.length(); i = i + 1 {
        payload.push(bs[i])
      }
    }
    Grease(_, raw) | Unknown(_, raw) =>
      for i = 0; i < raw.length(); i = i + 1 {
        payload.push(raw[i])
      }
  }
  let out : Array[Byte] = []
  write_varint_arr(out, ftype)
  write_varint_arr(out, payload.length().to_uint64())
  for i = 0; i < payload.length(); i = i + 1 {
    out.push(payload[i])
  }
  out
}

///|
pub enum FrameParseResult {
  Parsed(H3Frame, Int) // (frame, total_bytes_consumed)
  NeedMore
  ProtocolErr(H3ErrorCode)
}

///|
/// Forbidden HTTP/2 frame types in HTTP/3 (RFC 9114 Section 7.2.8).
pub fn is_forbidden_h2_frame(ftype : UInt64) -> Bool {
  ftype == 0x02UL || ftype == 0x06UL || ftype == 0x08UL || ftype == 0x09UL
}

///|
/// Forbidden HTTP/2 setting identifiers in HTTP/3 (RFC 9114 Section 7.2.4.1).
pub fn is_forbidden_h2_setting(sid : UInt64) -> Bool {
  sid == 0x02UL || sid == 0x03UL || sid == 0x04UL || sid == 0x05UL
}

///|
/// Incrementally parse a single HTTP/3 frame from `buf` starting at `offset`.
pub fn parse_h3_frame(buf : Array[Byte], offset : Int) -> FrameParseResult {
  let n = buf.length()
  if offset >= n {
    return NeedMore
  }
  let (ftype, tlen) = match decode_varint(buf, offset) {
    Decoded(v, c) => (v, c)
    Incomplete => return NeedMore
    Overflow => return ProtocolErr(H3FrameError)
  }
  if is_forbidden_h2_frame(ftype) {
    return ProtocolErr(H3FrameUnexpected)
  }
  let (flen_u64, llen) = match decode_varint(buf, offset + tlen) {
    Decoded(v, c) => (v, c)
    Incomplete => return NeedMore
    Overflow => return ProtocolErr(H3FrameError)
  }
  if flen_u64 > 1048576UL {
    return ProtocolErr(H3ExcessiveLoad)
  }
  let flen = flen_u64.to_int()
  let payload_start = offset + tlen + llen
  let total_consumed = tlen + llen + flen
  if payload_start + flen > n {
    return NeedMore
  }

  if ftype == FRAME_DATA {
    Parsed(Data(slice_bytes(buf, payload_start, flen)), total_consumed)
  } else if ftype == FRAME_HEADERS {
    Parsed(Headers(slice_bytes(buf, payload_start, flen)), total_consumed)
  } else if ftype == FRAME_CANCEL_PUSH {
    match decode_varint(buf, payload_start) {
      Decoded(pid, c) =>
        if c != flen {
          ProtocolErr(H3FrameError)
        } else {
          Parsed(CancelPush(pid), total_consumed)
        }
      _ => ProtocolErr(H3FrameError)
    }
  } else if ftype == FRAME_SETTINGS {
    let pairs : Array[SettingPair] = []
    let mut cur = payload_start
    let end = payload_start + flen
    while cur < end {
      let (sid, c1) = match decode_varint(buf, cur) {
        Decoded(v, c) => (v, c)
        _ => return ProtocolErr(H3FrameError)
      }
      cur = cur + c1
      if cur > end {
        return ProtocolErr(H3FrameError)
      }
      let (sval, c2) = match decode_varint(buf, cur) {
        Decoded(v, c) => (v, c)
        _ => return ProtocolErr(H3FrameError)
      }
      cur = cur + c2
      if cur > end {
        return ProtocolErr(H3FrameError)
      }
      if is_forbidden_h2_setting(sid) {
        return ProtocolErr(H3SettingsError)
      }
      // Duplicate setting ID check (RFC 9114 Section 7.2.4)
      for j = 0; j < pairs.length(); j = j + 1 {
        if pairs[j].id == sid {
          return ProtocolErr(H3SettingsError)
        }
      }
      pairs.push({ id: sid, value: sval })
    }
    Parsed(Settings(pairs), total_consumed)
  } else if ftype == FRAME_PUSH_PROMISE {
    match decode_varint(buf, payload_start) {
      Decoded(pid, c) =>
        if c > flen {
          ProtocolErr(H3FrameError)
        } else {
          let hb = slice_bytes(buf, payload_start + c, flen - c)
          Parsed(PushPromise(pid, hb), total_consumed)
        }
      _ => ProtocolErr(H3FrameError)
    }
  } else if ftype == FRAME_GOAWAY {
    match decode_varint(buf, payload_start) {
      Decoded(gid, c) =>
        if c != flen {
          ProtocolErr(H3FrameError)
        } else {
          Parsed(GoAway(gid), total_consumed)
        }
      _ => ProtocolErr(H3FrameError)
    }
  } else if ftype == FRAME_MAX_PUSH_ID {
    match decode_varint(buf, payload_start) {
      Decoded(mpid, c) =>
        if c != flen {
          ProtocolErr(H3FrameError)
        } else {
          Parsed(MaxPushId(mpid), total_consumed)
        }
      _ => ProtocolErr(H3FrameError)
    }
  } else if ftype == FRAME_PRIORITY_UPDATE_REQ {
    match decode_varint(buf, payload_start) {
      Decoded(eid, c) =>
        if c > flen {
          ProtocolErr(H3FrameError)
        } else {
          let pstr = bytes_to_ascii(buf, payload_start + c, flen - c)
          Parsed(PriorityUpdateRequest(eid, parse_priority_field(pstr)), total_consumed)
        }
      _ => ProtocolErr(H3FrameError)
    }
  } else if ftype == FRAME_PRIORITY_UPDATE_PUSH {
    match decode_varint(buf, payload_start) {
      Decoded(eid, c) =>
        if c > flen {
          ProtocolErr(H3FrameError)
        } else {
          let pstr = bytes_to_ascii(buf, payload_start + c, flen - c)
          Parsed(PriorityUpdatePush(eid, parse_priority_field(pstr)), total_consumed)
        }
      _ => ProtocolErr(H3FrameError)
    }
  } else if is_grease_id(ftype) {
    Parsed(Grease(ftype, slice_bytes(buf, payload_start, flen)), total_consumed)
  } else {
    Parsed(Unknown(ftype, slice_bytes(buf, payload_start, flen)), total_consumed)
  }
}

///|
/// Digest an H3Frame AST node into an FNV-1a 64-bit accumulator.
pub fn digest_h3_frame(acc : UInt64, frame : H3Frame) -> UInt64 {
  let mut h = fnv1a_u64(acc, frame.frame_type_id())
  match frame {
    Data(d) => {
      h = fnv1a_int(h, d.length())
      fnv1a_bytes(h, d)
    }
    Headers(hb) => {
      h = fnv1a_int(h, hb.length())
      fnv1a_bytes(h, hb)
    }
    CancelPush(pid) => fnv1a_u64(h, pid)
    Settings(pairs) => {
      for i = 0; i < pairs.length(); i = i + 1 {
        h = fnv1a_u64(h, pairs[i].id)
        h = fnv1a_u64(h, pairs[i].value)
      }
      h
    }
    PushPromise(pid, hb) => {
      h = fnv1a_u64(h, pid)
      fnv1a_bytes(h, hb)
    }
    GoAway(id) => fnv1a_u64(h, id)
    MaxPushId(id) => fnv1a_u64(h, id)
    PriorityUpdateRequest(eid, p) => {
      h = fnv1a_u64(h, eid)
      h = fnv1a_int(h, p.urgency)
      fnv1a_int(h, if p.incremental { 1 } else { 0 })
    }
    PriorityUpdatePush(eid, p) => {
      h = fnv1a_u64(h, eid)
      fnv1a_int(h, p.urgency)
    }
    Grease(ft, raw) | Unknown(ft, raw) => {
      h = fnv1a_u64(h, ft)
      fnv1a_int(h, raw.length())
    }
  }
}
