///|
/// Stateful Streaming L7 DPI Flow Classifier & Structural Protocol Dissectors

fn read_u16_be(data : Array[Byte], off : Int) -> Int {
  (data[off].to_int() << 8) | data[off + 1].to_int()
}

///|
fn slice_ascii(data : Array[Byte], off : Int, len : Int) -> String {
  let sb = StringBuilder(capacity=len)
  for i = 0; i < len; i = i + 1 {
    let b = data[off + i].to_int() & 0x7f
    if b >= 32 && b < 127 {
      sb.write_char(Int::unsafe_to_char(b))
    }
  }
  sb.to_string()
}

///|
/// Extract TLS ClientHello Server Name Indication (SNI) extension (0x0000).
pub fn extract_tls_sni(payload : Array[Byte]) -> String? {
  let n = payload.length()
  if n < 44 {
    return None
  }
  if payload[0] != b'\x16' || payload[1] != b'\x03' || payload[5] != b'\x01' {
    return None
  }
  let mut pos = 43 // record(5) + hs_hdr(4) + ver(2) + random(32)
  if pos >= n {
    return None
  }
  let sid_len = payload[pos].to_int()
  pos = pos + 1 + sid_len
  if pos + 2 > n {
    return None
  }
  let cs_len = read_u16_be(payload, pos)
  pos = pos + 2 + cs_len
  if pos + 1 > n {
    return None
  }
  let comp_len = payload[pos].to_int()
  pos = pos + 1 + comp_len
  if pos + 2 > n {
    return None
  }
  let ext_total = read_u16_be(payload, pos)
  pos = pos + 2
  let ext_end = if pos + ext_total < n { pos + ext_total } else { n }
  while pos + 4 <= ext_end {
    let etype = read_u16_be(payload, pos)
    let elen = read_u16_be(payload, pos + 2)
    pos = pos + 4
    if pos + elen > ext_end {
      break
    }
    if etype == 0 && elen >= 5 {
      let list_len = read_u16_be(payload, pos)
      let name_type = payload[pos + 2].to_int()
      let name_len = read_u16_be(payload, pos + 3)
      if name_type == 0 && 5 + name_len <= elen && list_len >= 3 + name_len {
        return Some(slice_ascii(payload, pos + 5, name_len))
      }
    }
    pos = pos + elen
  }
  None
}

///|
/// Extract HTTP Host header value if present.
pub fn extract_http_host(payload : Array[Byte]) -> String? {
  let s = slice_ascii(payload, 0, payload.length())
  let marker = "Host: "
  let n = s.length()
  let m = marker.length()
  for i = 0; i + m <= n; i = i + 1 {
    let mut matched = true
    for j = 0; j < m; j = j + 1 {
      if s[i + j] != marker[j] {
        matched = false
        break
      }
    }
    if matched {
      let sb = StringBuilder(capacity=32)
      let mut k = i + m
      while k < n && s[k] != '\r' && s[k] != '\n' {
        sb.write_char(Int::unsafe_to_char(s[k].to_int()))
        k = k + 1
      }
      return Some(sb.to_string())
    }
  }
  None
}

///|
pub struct FlowState {
  flow_id : UInt64
  cursor : AcCursor
  buffer : Array[Byte]
  scores : Array[Int] // indexed by l7_proto_id (0..9)
  mut verdict : L7Proto
  mut total_hits : Int
  mut split_boundary_hits : Int
  mut extracted_meta : String
}

///|
pub fn FlowState::new(flow_id : UInt64, ac : AcAutomaton) -> FlowState {
  {
    flow_id,
    cursor: AcCursor::new(ac),
    buffer: [],
    scores: Array::make(10, 0),
    verdict: ProtoUnknown,
    total_hits: 0,
    split_boundary_hits: 0,
    extracted_meta: "",
  }
}

///|
pub struct DpiEngine {
  automaton : AcAutomaton
  flows : @hashmap.HashMap[UInt64, FlowState]
  flow_ids : Array[UInt64]
}

///|
pub fn DpiEngine::new() -> DpiEngine {
  {
    automaton: build_dpi_automaton(),
    flows: @hashmap.HashMap([], capacity=128),
    flow_ids: [],
  }
}

///|
pub fn DpiEngine::feed_packet(
  self : DpiEngine,
  flow_id : UInt64,
  chunk : Array[Byte],
) -> L7Proto {
  let st = match self.flows.get(flow_id) {
    Some(f) => f
    None => {
      let f = FlowState::new(flow_id, self.automaton)
      self.flows.set(flow_id, f)
      self.flow_ids.push(flow_id)
      f
    }
  }
  let chunk_start = st.cursor.stream_pos
  if st.buffer.length() < 512 {
    for i = 0; i < chunk.length() && st.buffer.length() < 512; i = i + 1 {
      st.buffer.push(chunk[i])
    }
  }

  let hits = st.cursor.step_chunk(self.automaton, chunk)
  for i = 0; i < hits.length(); i = i + 1 {
    let hit = hits[i]
    st.total_hits = st.total_hits + 1
    if hit.start_offset < chunk_start {
      st.split_boundary_hits = st.split_boundary_hits + 1
    }
    let pid = l7_proto_id(hit.proto)
    st.scores[pid] = st.scores[pid] + hit.weight
  }

  // Re-evaluate winning L7 verdict
  let protos : Array[L7Proto] = [
    ProtoUnknown, ProtoTls, ProtoHttp, ProtoHttp2Grpc, ProtoSsh,
    ProtoBitTorrent, ProtoMqtt, ProtoRedis, ProtoSmtp, ProtoDns,
  ]
  let mut best_score = 0
  let mut best_proto = ProtoUnknown
  for p = 1; p < protos.length(); p = p + 1 {
    if st.scores[p] > best_score {
      best_score = st.scores[p]
      best_proto = protos[p]
    }
  }
  st.verdict = best_proto

  if st.extracted_meta == "" {
    match best_proto {
      ProtoTls =>
        match extract_tls_sni(st.buffer) {
          Some(sni) => st.extracted_meta = sni
          None => ()
        }
      ProtoHttp | ProtoHttp2Grpc | ProtoDns =>
        match extract_http_host(st.buffer) {
          Some(host) => st.extracted_meta = host
          None => ()
        }
      _ => ()
    }
  }
  st.verdict
}
