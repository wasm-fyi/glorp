///|
/// RFC 9114 HTTP/3 Connection Stream Multiplexer with RFC 9204 QPACK
/// Blocked-Stream Resolution, RFC 9218 Priority Scheduling (@priority_queue),
/// and GOAWAY Graceful Drain.

///|
/// Priority scheduler entry (RFC 9218: lower urgency number = higher priority).
pub struct SchedEntry {
  stream_id : UInt64
  urgency : Int
  incremental : Bool
  seq : Int
}

///|
pub impl Eq for SchedEntry with equal(self, other) {
  self.stream_id == other.stream_id && self.seq == other.seq
}

///|
/// Max-heap ordering: smaller urgency wins; tie-break by smaller seq, then smaller stream_id.
pub impl Compare for SchedEntry with compare(self, other) {
  if self.urgency != other.urgency {
    other.urgency - self.urgency
  } else if self.seq != other.seq {
    other.seq - self.seq
  } else if self.stream_id < other.stream_id {
    1
  } else if self.stream_id > other.stream_id {
    -1
  } else {
    0
  }
}

///|
/// Pending unidirectional stream whose type varint hasn't completed yet.
pub struct PendingUni {
  stream_id : UInt64
  mut buf : Array[Byte]
}

///|
pub struct PushRecord {
  push_id : UInt64
  parent_stream_id : UInt64
  mut cancelled : Bool
  mut bound_stream_id : UInt64
  promised_headers : Array[HeaderField]
}

///|
pub struct H3Mux {
  is_server : Bool
  local_settings : H3Settings
  peer_settings : H3Settings
  qpack_decoder : QpackTable
  qpack_encoder : QpackTable
  streams : Array[H3Stream]
  pending_uni : Array[PendingUni]
  pushes : Array[PushRecord]
  sched_queue : @priority_queue.PriorityQueue[SchedEntry]
  decoder_stream_out : Array[Byte]
  encoder_stream_out : Array[Byte]
  control_stream_out : Array[Byte]
  mut peer_control_id : Int64
  mut peer_qpack_enc_id : Int64
  mut peer_qpack_dec_id : Int64
  mut peer_goaway_id : Int64 // -1 if none received
  mut local_goaway_id : Int64 // -1 if not draining
  mut draining : Bool
  mut max_push_id : Int64
  mut highest_bidi_seen : UInt64
  mut blocked_count : Int
  mut total_unblocked : Int
  mut total_frames_parsed : Int
  mut total_responses_sent : Int
  mut total_errors : Int
  mut last_error : H3ErrorCode
  mut sched_seq : Int
  mut response_digest : UInt64
}

///|
pub fn H3Mux::new(is_server : Bool, qpack_cap : Int, max_blocked : Int) -> H3Mux {
  let local_s = H3Settings::default()
  local_s.qpack_max_table_capacity = qpack_cap
  local_s.qpack_blocked_streams = max_blocked
  let mux : H3Mux = {
    is_server,
    local_settings: local_s,
    peer_settings: H3Settings::default(),
    qpack_decoder: QpackTable::new(qpack_cap),
    qpack_encoder: QpackTable::new(qpack_cap),
    streams: [],
    pending_uni: [],
    pushes: [],
    sched_queue: @priority_queue.new(),
    decoder_stream_out: [],
    encoder_stream_out: [],
    control_stream_out: [],
    peer_control_id: -1L,
    peer_qpack_enc_id: -1L,
    peer_qpack_dec_id: -1L,
    peer_goaway_id: -1L,
    local_goaway_id: -1L,
    draining: false,
    max_push_id: -1L,
    highest_bidi_seen: 0UL,
    blocked_count: 0,
    total_unblocked: 0,
    total_frames_parsed: 0,
    total_responses_sent: 0,
    total_errors: 0,
    last_error: H3NoError,
    sched_seq: 0,
    response_digest: fnv1a_init(),
  }
  // Emit local SETTINGS on control_stream_out
  write_varint_arr(mux.control_stream_out, UNI_CONTROL)
  let sf = encode_h3_frame(
    Settings([
      { id: SETTING_QPACK_MAX_TABLE_CAPACITY, value: qpack_cap.to_uint64() },
      { id: SETTING_MAX_FIELD_SECTION_SIZE, value: 65536UL },
      { id: SETTING_QPACK_BLOCKED_STREAMS, value: max_blocked.to_uint64() },
      { id: SETTING_H3_DATAGRAM, value: 1UL },
    ]),
  )
  for i = 0; i < sf.length(); i = i + 1 {
    mux.control_stream_out.push(sf[i])
  }
  mux
}

///|
pub fn is_uni_stream(stream_id : UInt64) -> Bool {
  (stream_id & 0x02UL) != 0UL
}

///|
pub fn is_client_initiated(stream_id : UInt64) -> Bool {
  (stream_id & 0x01UL) == 0UL
}

///|
pub fn H3Mux::find_stream(self : H3Mux, stream_id : UInt64) -> H3Stream? {
  for i = 0; i < self.streams.length(); i = i + 1 {
    if self.streams[i].stream_id == stream_id {
      return Some(self.streams[i])
    }
  }
  None
}

///|
pub fn H3Mux::record_error(self : H3Mux, err : H3ErrorCode) -> H3ErrorCode {
  self.total_errors = self.total_errors + 1
  self.last_error = err
  err
}

///|
/// Initiate graceful GOAWAY drain (RFC 9114 Section 5.2).
/// Rejects any newly arriving bidi stream with ID >= goaway_id while allowing
/// in-flight streams < goaway_id to finish cleanly.
pub fn H3Mux::initiate_goaway(self : H3Mux, next_stream_id : UInt64) -> H3ErrorCode {
  let gid = next_stream_id.reinterpret_as_int64()
  if self.local_goaway_id >= 0L && gid > self.local_goaway_id {
    return self.record_error(H3IdError)
  }
  self.local_goaway_id = gid
  self.draining = true
  let gf = encode_h3_frame(GoAway(next_stream_id))
  for i = 0; i < gf.length(); i = i + 1 {
    self.control_stream_out.push(gf[i])
  }
  H3NoError
}

///|
/// Feed raw QUIC STREAM bytes for any unidirectional or bidirectional stream.
pub fn H3Mux::on_stream_data(
  self : H3Mux,
  stream_id : UInt64,
  chunk : Array[Byte],
  fin : Bool,
) -> H3ErrorCode {
  if is_uni_stream(stream_id) {
    self.on_uni_stream_data(stream_id, chunk, fin)
  } else {
    self.on_bidi_stream_data(stream_id, chunk, fin)
  }
}

///|
fn H3Mux::on_uni_stream_data(
  self : H3Mux,
  stream_id : UInt64,
  chunk : Array[Byte],
  fin : Bool,
) -> H3ErrorCode {
  match self.find_stream(stream_id) {
    Some(st) => self.process_existing_uni(st, chunk, fin)
    None => {
      // Find or create pending unidirectional stream buffer to decode type varint
      let mut found_idx = -1
      for i = 0; i < self.pending_uni.length(); i = i + 1 {
        if self.pending_uni[i].stream_id == stream_id {
          found_idx = i
          break
        }
      }
      if found_idx < 0 {
        let p : PendingUni = { stream_id, buf: [] }
        for i = 0; i < chunk.length(); i = i + 1 {
          p.buf.push(chunk[i])
        }
        self.pending_uni.push(p)
        found_idx = self.pending_uni.length() - 1
      } else {
        let p = self.pending_uni[found_idx]
        for i = 0; i < chunk.length(); i = i + 1 {
          p.buf.push(chunk[i])
        }
      }
      let p = self.pending_uni[found_idx]
      match decode_varint(p.buf, 0) {
        Incomplete =>
          if fin {
            self.record_error(H3StreamCreationError)
          } else {
            H3NoError
          }
        Overflow => self.record_error(H3StreamCreationError)
        Decoded(utype, consumed) => {
          let rem = slice_bytes(p.buf, consumed, p.buf.length() - consumed)
          p.buf = []
          let sid_i64 = stream_id.reinterpret_as_int64()
          if utype == UNI_CONTROL {
            if self.peer_control_id >= 0L {
              return self.record_error(H3StreamCreationError)
            }
            self.peer_control_id = sid_i64
            let st = H3Stream::new(stream_id, Control)
            self.streams.push(st)
            self.process_existing_uni(st, rem, fin)
          } else if utype == UNI_QPACK_ENCODER {
            if self.peer_qpack_enc_id >= 0L {
              return self.record_error(H3StreamCreationError)
            }
            self.peer_qpack_enc_id = sid_i64
            let st = H3Stream::new(stream_id, QpackEncoder)
            self.streams.push(st)
            self.process_existing_uni(st, rem, fin)
          } else if utype == UNI_QPACK_DECODER {
            if self.peer_qpack_dec_id >= 0L {
              return self.record_error(H3StreamCreationError)
            }
            self.peer_qpack_dec_id = sid_i64
            let st = H3Stream::new(stream_id, QpackDecoder)
            self.streams.push(st)
            self.process_existing_uni(st, rem, fin)
          } else if utype == UNI_PUSH {
            // Decode push_id varint immediately following UNI_PUSH type
            match decode_varint(rem, 0) {
              Decoded(pid, pc) => {
                if self.max_push_id >= 0L && pid.reinterpret_as_int64() > self.max_push_id {
                  return self.record_error(H3IdError)
                }
                let st = H3Stream::new(stream_id, Push(pid))
                self.streams.push(st)
                for j = 0; j < self.pushes.length(); j = j + 1 {
                  if self.pushes[j].push_id == pid {
                    self.pushes[j].bound_stream_id = stream_id
                  }
                }
                let rem2 = slice_bytes(rem, pc, rem.length() - pc)
                self.process_existing_uni(st, rem2, fin)
              }
              _ => self.record_error(H3StreamCreationError)
            }
          } else {
            // Unknown or GREASE unidirectional stream -> silently ignored per RFC 9114 Section 6.2
            let st = H3Stream::new(stream_id, UnknownUni(utype))
            self.streams.push(st)
            if fin {
              st.state = Closed
            }
            H3NoError
          }
        }
      }
    }
  }
}

///|
fn H3Mux::process_existing_uni(
  self : H3Mux,
  st : H3Stream,
  chunk : Array[Byte],
  fin : Bool,
) -> H3ErrorCode {
  st.append_rx(chunk)
  match st.kind {
    Control => {
      if fin {
        return self.record_error(H3ClosedCriticalStream)
      }
      self.drain_control_frames(st)
    }
    QpackEncoder => {
      if fin {
        return self.record_error(H3ClosedCriticalStream)
      }
      let prev_ic = self.qpack_decoder.insert_count
      let (consumed, _applied, ok) = self.qpack_decoder.apply_encoder_stream(st.rx_buf)
      if !ok {
        return self.record_error(QpackEncoderStreamError)
      }
      st.consume_rx(consumed)
      let delta = self.qpack_decoder.insert_count - prev_ic
      if delta > 0 {
        encode_qpack_insert_count_inc(self.decoder_stream_out, delta)
        let unblock_err = self.try_unblock_streams()
        match unblock_err {
          H3NoError => H3NoError
          _ => unblock_err
        }
      } else {
        H3NoError
      }
    }
    QpackDecoder => {
      if fin {
        return self.record_error(H3ClosedCriticalStream)
      }
      let (consumed, _applied, ok) = self.qpack_encoder.apply_decoder_stream(st.rx_buf)
      if !ok {
        return self.record_error(QpackDecoderStreamError)
      }
      st.consume_rx(consumed)
      H3NoError
    }
    Push(pid) => {
      let err = self.drain_request_frames(st, true)
      if fin {
        st.fin_received = true
        st.state = Closed
      }
      ignore(pid)
      err
    }
    UnknownUni(_) => {
      st.rx_buf = []
      if fin {
        st.state = Closed
      }
      H3NoError
    }
    RequestBidi => self.record_error(H3InternalError)
  }
}

///|
fn H3Mux::drain_control_frames(self : H3Mux, st : H3Stream) -> H3ErrorCode {
  let mut offset = 0
  while offset < st.rx_buf.length() {
    match parse_h3_frame(st.rx_buf, offset) {
      NeedMore => break
      ProtocolErr(ec) => return self.record_error(ec)
      Parsed(frame, consumed) => {
        offset = offset + consumed
        self.total_frames_parsed = self.total_frames_parsed + 1
        st.frames.push(frame)
        st.hook_digest = (st.on_frame_hook)(st, frame)

        // RFC 9114 Section 6.2.1: First frame on control stream MUST be SETTINGS
        if !self.peer_settings.received {
          match frame {
            Settings(pairs) => {
              self.peer_settings.received = true
              for i = 0; i < pairs.length(); i = i + 1 {
                let p = pairs[i]
                if p.id == SETTING_QPACK_MAX_TABLE_CAPACITY {
                  let cap = p.value.to_int()
                  self.peer_settings.qpack_max_table_capacity = cap
                  if cap < self.qpack_encoder.max_capacity {
                    ignore(self.qpack_encoder.set_capacity(cap))
                  }
                } else if p.id == SETTING_MAX_FIELD_SECTION_SIZE {
                  self.peer_settings.max_field_section_size = p.value.to_int()
                } else if p.id == SETTING_QPACK_BLOCKED_STREAMS {
                  self.peer_settings.qpack_blocked_streams = p.value.to_int()
                } else if p.id == SETTING_ENABLE_CONNECT_PROTOCOL {
                  self.peer_settings.enable_connect_protocol = p.value == 1UL
                } else if p.id == SETTING_H3_DATAGRAM {
                  self.peer_settings.h3_datagram = p.value == 1UL
                }
              }
            }
            _ => return self.record_error(H3MissingSettings)
          }
        } else {
          match frame {
            Settings(_) => return self.record_error(H3FrameUnexpected)
            Data(_) | Headers(_) | PushPromise(_, _) =>
              return self.record_error(H3FrameUnexpected)
            GoAway(gid) => {
              let gid_i64 = gid.reinterpret_as_int64()
              if self.peer_goaway_id >= 0L && gid_i64 > self.peer_goaway_id {
                return self.record_error(H3IdError)
              }
              self.peer_goaway_id = gid_i64
            }
            MaxPushId(mpid) => {
              let mp_i64 = mpid.reinterpret_as_int64()
              if self.max_push_id >= 0L && mp_i64 < self.max_push_id {
                return self.record_error(H3IdError)
              }
              self.max_push_id = mp_i64
            }
            CancelPush(pid) =>
              for j = 0; j < self.pushes.length(); j = j + 1 {
                if self.pushes[j].push_id == pid {
                  self.pushes[j].cancelled = true
                }
              }
            PriorityUpdateRequest(eid, prio) =>
              match self.find_stream(eid) {
                Some(target) => {
                  target.priority.urgency = prio.urgency
                  target.priority.incremental = prio.incremental
                }
                None => ()
              }
            PriorityUpdatePush(eid, prio) => {
              ignore(eid)
              ignore(prio)
            }
            Grease(_, _) | Unknown(_, _) => ()
          }
        }
      }
    }
  }
  st.consume_rx(offset)
  H3NoError
}

///|
fn H3Mux::on_bidi_stream_data(
  self : H3Mux,
  stream_id : UInt64,
  chunk : Array[Byte],
  fin : Bool,
) -> H3ErrorCode {
  // Check GOAWAY graceful drain rejection for newly opened streams >= local_goaway_id
  let st = match self.find_stream(stream_id) {
    Some(existing) => existing
    None => {
      if self.local_goaway_id >= 0L && stream_id.reinterpret_as_int64() >= self.local_goaway_id {
        return self.record_error(H3RequestRejected)
      }
      if stream_id >= self.highest_bidi_seen {
        self.highest_bidi_seen = stream_id + 4UL
      }
      let created = H3Stream::new(stream_id, RequestBidi)
      self.streams.push(created)
      created
    }
  }

  match st.state {
    Reset(_) | Closed => return self.record_error(H3StreamCreationError)
    _ => ()
  }

  st.append_rx(chunk)
  let err = self.drain_request_frames(st, false)
  match err {
    H3NoError => ()
    _ => return err
  }

  if fin {
    st.fin_received = true
    match st.state {
      BlockedOnQpack(_) => ()
      _ => {
        if st.expected_content_len >= 0 && st.body_bytes != st.expected_content_len {
          st.state = Reset(H3MessageError.to_wire())
          return self.record_error(H3MessageError)
        }
        st.state = HalfClosedRemote
        st.phase = Finished
        self.enqueue_response_sched(st)
      }
    }
  }
  H3NoError
}

///|
fn H3Mux::drain_request_frames(
  self : H3Mux,
  st : H3Stream,
  is_push : Bool,
) -> H3ErrorCode {
  let mut offset = 0
  while offset < st.rx_buf.length() {
    match parse_h3_frame(st.rx_buf, offset) {
      NeedMore => break
      ProtocolErr(ec) => return self.record_error(ec)
      Parsed(frame, consumed) => {
        offset = offset + consumed
        self.total_frames_parsed = self.total_frames_parsed + 1
        st.frames.push(frame)
        st.hook_digest = (st.on_frame_hook)(st, frame)

        match frame {
          Settings(_) | GoAway(_) | MaxPushId(_) | CancelPush(_) | PriorityUpdateRequest(_, _) | PriorityUpdatePush(_, _) =>
            return self.record_error(H3FrameUnexpected)
          Headers(hb) => {
            let is_trailer = match st.phase {
              ExpectHeaders => false
              ExpectDataOrTrailers => true
              ExpectEnd | Finished => return self.record_error(H3FrameUnexpected)
            }
            let dec_err = self.decode_stream_headers(st, hb, is_trailer, is_push)
            match dec_err {
              H3NoError => ()
              _ => return dec_err
            }
          }
          Data(payload) => {
            match st.phase {
              ExpectHeaders =>
                if st.blocked_headers.length() == 0 {
                  return self.record_error(H3FrameUnexpected)
                }
              ExpectEnd | Finished => return self.record_error(H3FrameUnexpected)
              ExpectDataOrTrailers => ()
            }
            st.body_bytes = st.body_bytes + payload.length()
            st.body_digest = fnv1a_bytes(st.body_digest, payload)
            st.flow_credit = st.flow_credit - payload.length()
          }
          PushPromise(pid, hb) => {
            if is_push {
              return self.record_error(H3FrameUnexpected)
            }
            if self.max_push_id >= 0L && pid.reinterpret_as_int64() > self.max_push_id {
              return self.record_error(H3IdError)
            }
            match self.qpack_decoder.decode_header_block(hb) {
              Ok(pheaders, ric) => {
                if ric > 0 {
                  encode_qpack_section_ack(self.decoder_stream_out, st.stream_id.to_int())
                }
                self.pushes.push({
                  push_id: pid,
                  parent_stream_id: st.stream_id,
                  cancelled: false,
                  bound_stream_id: 0UL,
                  promised_headers: pheaders,
                })
              }
              Blocked(_) =>
                self.pushes.push({
                  push_id: pid,
                  parent_stream_id: st.stream_id,
                  cancelled: false,
                  bound_stream_id: 0UL,
                  promised_headers: [],
                })
              Error(_) => return self.record_error(QpackDecompressionFailed)
            }
          }
          Grease(_, _) | Unknown(_, _) => ()
        }
      }
    }
  }
  st.consume_rx(offset)
  H3NoError
}

///|
fn H3Mux::decode_stream_headers(
  self : H3Mux,
  st : H3Stream,
  hb : Array[Byte],
  is_trailer : Bool,
  is_push : Bool,
) -> H3ErrorCode {
  match self.qpack_decoder.decode_header_block(hb) {
    Ok(fields, ric) => {
      if ric > 0 {
        encode_qpack_section_ack(self.decoder_stream_out, st.stream_id.to_int())
      }
      self.apply_decoded_headers(st, fields, is_trailer, is_push)
    }
    Blocked(ric) => {
      if self.blocked_count >= self.local_settings.qpack_blocked_streams {
        return self.record_error(QpackDecompressionFailed)
      }
      st.blocked_headers.push({ block: hb, ric, is_trailer })
      st.state = BlockedOnQpack(ric)
      self.blocked_count = self.blocked_count + 1
      H3NoError
    }
    Error(_) => self.record_error(QpackDecompressionFailed)
  }
}

///|
fn H3Mux::apply_decoded_headers(
  self : H3Mux,
  st : H3Stream,
  fields : Array[HeaderField],
  is_trailer : Bool,
  is_push : Bool,
) -> H3ErrorCode {
  if !is_trailer {
    if !is_push {
      let (ok, cl, prio_opt) = validate_request_headers(
        fields,
        self.local_settings.max_field_section_size,
      )
      if !ok {
        return self.record_error(H3MessageError)
      }
      st.expected_content_len = cl
      match prio_opt {
        Some(p) => {
          st.priority.urgency = p.urgency
          st.priority.incremental = p.incremental
        }
        None => ()
      }
    }
    for i = 0; i < fields.length(); i = i + 1 {
      st.headers.push(fields[i])
    }
    st.phase = ExpectDataOrTrailers
  } else {
    if !validate_trailers(fields) {
      return self.record_error(H3MessageError)
    }
    for i = 0; i < fields.length(); i = i + 1 {
      st.trailers.push(fields[i])
    }
    st.phase = ExpectEnd
  }
  H3NoError
}

///|
/// Re-attempt QPACK decoding for all streams blocked on Required Insert Count.
fn H3Mux::try_unblock_streams(self : H3Mux) -> H3ErrorCode {
  let cur_ic = self.qpack_decoder.insert_count
  for i = 0; i < self.streams.length(); i = i + 1 {
    let st = self.streams[i]
    match st.state {
      BlockedOnQpack(ric) =>
        if cur_ic >= ric {
          let remaining : Array[BlockedHeader] = []
          let mut still_blocked = -1
          for j = 0; j < st.blocked_headers.length(); j = j + 1 {
            let bh = st.blocked_headers[j]
            match self.qpack_decoder.decode_header_block(bh.block) {
              Ok(fields, dec_ric) => {
                if dec_ric > 0 {
                  encode_qpack_section_ack(self.decoder_stream_out, st.stream_id.to_int())
                }
                let err = self.apply_decoded_headers(st, fields, bh.is_trailer, false)
                match err {
                  H3NoError => ()
                  _ => return err
                }
              }
              Blocked(nric) => {
                remaining.push(bh)
                if still_blocked < 0 {
                  still_blocked = nric
                }
              }
              Error(_) => return self.record_error(QpackDecompressionFailed)
            }
          }
          st.blocked_headers.clear()
          for j = 0; j < remaining.length(); j = j + 1 {
            st.blocked_headers.push(remaining[j])
          }
          if still_blocked >= 0 {
            st.state = BlockedOnQpack(still_blocked)
          } else {
            self.blocked_count = self.blocked_count - 1
            self.total_unblocked = self.total_unblocked + 1
            if st.fin_received {
              if st.expected_content_len >= 0 && st.body_bytes != st.expected_content_len {
                st.state = Reset(H3MessageError.to_wire())
                return self.record_error(H3MessageError)
              }
              st.state = HalfClosedRemote
              st.phase = Finished
              self.enqueue_response_sched(st)
            } else {
              st.state = Open
            }
          }
        }
      _ => ()
    }
  }
  H3NoError
}

///|
pub fn H3Mux::reset_stream(self : H3Mux, stream_id : UInt64, err_code : UInt64) -> Unit {
  match self.find_stream(stream_id) {
    Some(st) => {
      match st.state {
        BlockedOnQpack(_) => {
          self.blocked_count = self.blocked_count - 1
          encode_qpack_stream_cancel(self.decoder_stream_out, stream_id.to_int())
        }
        _ => ()
      }
      st.state = Reset(err_code)
    }
    None => ()
  }
}

///|
fn H3Mux::enqueue_response_sched(self : H3Mux, st : H3Stream) -> Unit {
  if st.response_sent {
    return
  }
  self.sched_seq = self.sched_seq + 1
  self.sched_queue.push({
    stream_id: st.stream_id,
    urgency: st.priority.urgency,
    incremental: st.priority.incremental,
    seq: self.sched_seq,
  })
}

///|
/// Drain priority scheduler queue, encoding HTTP/3 response HEADERS + DATA frames
/// using the local QPACK encoder and closing completed request streams.
pub fn H3Mux::flush_scheduled_responses(self : H3Mux, max_count : Int) -> Int {
  let mut sent = 0
  while sent < max_count {
    match self.sched_queue.pop() {
      None => break
      Some(ent) =>
        match self.find_stream(ent.stream_id) {
          Some(st) =>
            match st.state {
              HalfClosedRemote => {
                // Build realistic HTTP/3 response headers
                let status_val = if st.body_bytes == 0 && st.headers.length() > 0 {
                  "200"
                } else {
                  "200"
                }
                let resp_body_len = 64 + (st.stream_id.to_int() % 192)
                let resp_headers : Array[HeaderField] = [
                  HeaderField::new(":status", status_val),
                  HeaderField::new("content-type", "application/json"),
                  HeaderField::new("content-length", resp_body_len.to_string()),
                  HeaderField::new("server", "glorp-h3/3.0"),
                  HeaderField::new("x-stream-prio", "u=" + st.priority.urgency.to_string()),
                  HeaderField::new("cache-control", "no-store"),
                ]
                let (hb, _ric) = self.qpack_encoder.encode_header_block(
                  resp_headers,
                  self.encoder_stream_out,
                  true,
                )
                let hframe = encode_h3_frame(Headers(hb))
                let body : Array[Byte] = Array::make(resp_body_len, b'\x00')
                let mut seed = st.body_digest ^ (st.stream_id * 0x9e3779b97f4a7c15UL)
                for k = 0; k < resp_body_len; k = k + 1 {
                  seed = fnv1a_int(seed, k)
                  body[k] = (seed & 0xffUL).to_byte()
                }
                let dframe = encode_h3_frame(Data(body))
                self.response_digest = fnv1a_u64(self.response_digest, st.stream_id)
                self.response_digest = fnv1a_bytes(self.response_digest, hframe)
                self.response_digest = fnv1a_bytes(self.response_digest, dframe)
                st.response_sent = true
                st.response_bytes = hframe.length() + dframe.length()
                st.state = Closed
                self.total_responses_sent = self.total_responses_sent + 1
                sent = sent + 1
              }
              _ => ()
            }
          None => ()
        }
    }
  }
  sent
}

///|
/// Count in-flight (non-closed, non-reset) bidirectional request streams.
pub fn H3Mux::active_request_count(self : H3Mux) -> Int {
  let mut cnt = 0
  for i = 0; i < self.streams.length(); i = i + 1 {
    let st = self.streams[i]
    match st.kind {
      RequestBidi =>
        match st.state {
          Closed | Reset(_) => ()
          _ => cnt = cnt + 1
        }
      _ => ()
    }
  }
  cnt
}

///|
/// Compute deterministic 64-bit FNV-1a digest over the entire HTTP/3 multiplexer state.
pub fn H3Mux::digest(self : H3Mux) -> UInt64 {
  let mut h = fnv1a_init()
  h = fnv1a_int(h, self.streams.length())
  h = fnv1a_int(h, self.total_frames_parsed)
  h = fnv1a_int(h, self.total_responses_sent)
  h = fnv1a_int(h, self.total_unblocked)
  h = fnv1a_int(h, self.total_errors)
  h = fnv1a_u64(h, self.last_error.to_wire())
  h = fnv1a_int(h, self.qpack_decoder.insert_count)
  h = fnv1a_int(h, self.qpack_decoder.evictions)
  h = fnv1a_int(h, self.qpack_encoder.insert_count)
  h = fnv1a_int(h, self.qpack_encoder.acks_received)
  h = fnv1a_int(h, self.qpack_encoder.known_received_count)
  h = fnv1a_u64(h, self.response_digest)
  h = fnv1a_bytes(h, self.decoder_stream_out)
  h = fnv1a_bytes(h, self.control_stream_out)
  for i = 0; i < self.streams.length(); i = i + 1 {
    h = fnv1a_u64(h, self.streams[i].digest())
  }
  for i = 0; i < self.pushes.length(); i = i + 1 {
    let pr = self.pushes[i]
    h = fnv1a_u64(h, pr.push_id)
    h = fnv1a_u64(h, pr.bound_stream_id)
    h = fnv1a_int(h, if pr.cancelled { 1 } else { 0 })
    h = fnv1a_int(h, pr.promised_headers.length())
  }
  h
}
