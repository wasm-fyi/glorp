///|
/// WasmGC Stream-State Objects, Frame AST Trees, HTTP Semantics Validator,
/// and Typed Function Reference Dispatch Hooks.

pub enum StreamKind {
  Control
  Push(UInt64)
  QpackEncoder
  QpackDecoder
  RequestBidi
  UnknownUni(UInt64)
}

///|
pub enum StreamState {
  Open
  HalfClosedRemote
  HalfClosedLocal
  BlockedOnQpack(Int) // waiting on required_insert_count
  Reset(UInt64)
  Closed
}

///|
pub enum RequestPhase {
  ExpectHeaders
  ExpectDataOrTrailers
  ExpectEnd
  Finished
}

///|
/// Pending encoded header block parked while waiting on QPACK encoder stream.
pub struct BlockedHeader {
  block : Array[Byte]
  ric : Int
  is_trailer : Bool
}

///|
/// WasmGC HTTP/3 Stream Object with frame AST list, incremental RX buffer,
/// RFC 9218 priority metadata, and typed function reference hook.
pub struct H3Stream {
  stream_id : UInt64
  kind : StreamKind
  mut state : StreamState
  mut phase : RequestPhase
  mut rx_buf : Array[Byte]
  frames : Array[H3Frame]
  headers : Array[HeaderField]
  trailers : Array[HeaderField]
  blocked_headers : Array[BlockedHeader]
  priority : H3Priority
  mut expected_content_len : Int // -1 if unspecified
  mut body_bytes : Int
  mut body_digest : UInt64
  mut response_sent : Bool
  mut response_bytes : Int
  mut fin_received : Bool
  mut flow_credit : Int
  // Typed function reference hook exercised on every accepted frame (WasmGC funcref)
  on_frame_hook : (H3Stream, H3Frame) -> UInt64
  mut hook_digest : UInt64
}

///|
pub fn default_stream_hook(st : H3Stream, frame : H3Frame) -> UInt64 {
  let mut h = fnv1a_u64(st.hook_digest, st.stream_id)
  h = fnv1a_u64(h, frame.frame_type_id())
  fnv1a_int(h, st.frames.length())
}

///|
pub fn control_stream_hook(st : H3Stream, frame : H3Frame) -> UInt64 {
  let h = fnv1a_u64(st.hook_digest, 0xC07701UL)
  digest_h3_frame(h, frame)
}

///|
pub fn push_stream_hook(st : H3Stream, frame : H3Frame) -> UInt64 {
  let mut h = fnv1a_u64(st.hook_digest, 0x50555348UL)
  h = fnv1a_u64(h, st.stream_id)
  fnv1a_u64(h, frame.frame_type_id())
}

///|
pub fn H3Stream::new(stream_id : UInt64, kind : StreamKind) -> H3Stream {
  let hook = match kind {
    Control => control_stream_hook
    Push(_) => push_stream_hook
    _ => default_stream_hook
  }
  {
    stream_id,
    kind,
    state: Open,
    phase: ExpectHeaders,
    rx_buf: [],
    frames: [],
    headers: [],
    trailers: [],
    blocked_headers: [],
    priority: H3Priority::default(),
    expected_content_len: -1,
    body_bytes: 0,
    body_digest: fnv1a_init(),
    response_sent: false,
    response_bytes: 0,
    fin_received: false,
    flow_credit: 65536,
    on_frame_hook: hook,
    hook_digest: fnv1a_init(),
  }
}

///|
pub fn H3Stream::append_rx(self : H3Stream, chunk : Array[Byte]) -> Unit {
  for i = 0; i < chunk.length(); i = i + 1 {
    self.rx_buf.push(chunk[i])
  }
}

///|
pub fn H3Stream::consume_rx(self : H3Stream, n : Int) -> Unit {
  let total = self.rx_buf.length()
  if n >= total {
    self.rx_buf = []
  } else if n > 0 {
    self.rx_buf = slice_bytes(self.rx_buf, n, total - n)
  }
}

///|
/// Parse non-negative ASCII decimal integer (for content-length header).
pub fn parse_decimal_int(s : String) -> Int {
  if s.length() == 0 {
    return -1
  }
  let mut acc = 0
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c < 48 || c > 57 {
      return -1
    }
    acc = acc * 10 + (c - 48)
  }
  acc
}

///|
/// RFC 9114 Section 4.3 HTTP/3 Request Header Validation.
/// Checks pseudo-header ordering, mandatory fields, lowercase field names,
/// field section size bound, and extracts content-length + priority header.
pub fn validate_request_headers(
  headers : Array[HeaderField],
  max_field_section_size : Int,
) -> (Bool, Int, H3Priority?) {
  let mut seen_regular = false
  let mut has_method = false
  let mut has_scheme = false
  let mut has_path = false
  let mut is_connect = false
  let mut total_size = 0
  let mut content_len = -1
  let mut prio : H3Priority? = None

  for i = 0; i < headers.length(); i = i + 1 {
    let f = headers[i]
    total_size = total_size + f.entry_size()
    if total_size > max_field_section_size {
      return (false, -1, None)
    }
    if f.name.length() == 0 {
      return (false, -1, None)
    }
    // Check no uppercase ASCII in field name
    for j = 0; j < f.name.length(); j = j + 1 {
      let c = f.name[j].to_int()
      if c >= 65 && c <= 90 {
        return (false, -1, None)
      }
    }
    let is_pseudo = f.name[0].to_int() == 58 // ':'
    if is_pseudo {
      if seen_regular {
        return (false, -1, None)
      }
      if f.name == ":method" {
        if has_method {
          return (false, -1, None)
        }
        has_method = true
        if f.value == "CONNECT" {
          is_connect = true
        }
      } else if f.name == ":scheme" {
        if has_scheme {
          return (false, -1, None)
        }
        has_scheme = true
      } else if f.name == ":path" {
        if has_path || f.value.length() == 0 {
          return (false, -1, None)
        }
        has_path = true
      } else if f.name == ":authority" {
        ()
      } else {
        return (false, -1, None)
      }
    } else {
      seen_regular = true
      // Connection-specific headers forbidden in HTTP/3 (RFC 9114 Section 4.2)
      if f.name == "connection" || f.name == "transfer-encoding" || f.name == "keep-alive" || f.name == "upgrade" {
        return (false, -1, None)
      }
      if f.name == "content-length" {
        let cl = parse_decimal_int(f.value)
        if cl < 0 {
          return (false, -1, None)
        }
        content_len = cl
      } else if f.name == "priority" {
        prio = Some(parse_priority_field(f.value))
      }
    }
  }
  if !has_method {
    return (false, -1, None)
  }
  if !is_connect && (!has_scheme || !has_path) {
    return (false, -1, None)
  }
  (true, content_len, prio)
}

///|
/// Validate trailer section (RFC 9114: no pseudo-headers allowed in trailers).
pub fn validate_trailers(trailers : Array[HeaderField]) -> Bool {
  for i = 0; i < trailers.length(); i = i + 1 {
    let f = trailers[i]
    if f.name.length() == 0 || f.name[0].to_int() == 58 {
      return false
    }
  }
  true
}

///|
/// Compute deterministic 64-bit digest of a WasmGC H3Stream object and its full frame AST.
pub fn H3Stream::digest(self : H3Stream) -> UInt64 {
  let mut h = fnv1a_init()
  h = fnv1a_u64(h, self.stream_id)
  h = fnv1a_int(h, self.frames.length())
  h = fnv1a_int(h, self.body_bytes)
  h = fnv1a_u64(h, self.body_digest)
  h = fnv1a_int(h, self.priority.urgency)
  h = fnv1a_int(h, if self.priority.incremental { 1 } else { 0 })
  h = fnv1a_int(h, self.response_bytes)
  h = fnv1a_u64(h, self.hook_digest)
  for i = 0; i < self.headers.length(); i = i + 1 {
    h = fnv1a_string(h, self.headers[i].name)
    h = fnv1a_string(h, self.headers[i].value)
  }
  for i = 0; i < self.trailers.length(); i = i + 1 {
    h = fnv1a_string(h, self.trailers[i].name)
    h = fnv1a_string(h, self.trailers[i].value)
  }
  for i = 0; i < self.frames.length(); i = i + 1 {
    h = digest_h3_frame(h, self.frames[i])
  }
  h
}
