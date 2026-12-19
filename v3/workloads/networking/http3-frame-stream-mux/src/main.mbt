///|
/// Full HTTP/3 RFC 9114 Stream Multiplexer Benchmark Workload
/// Exercises:
///   - Control stream SETTINGS + GREASE + MAX_PUSH_ID + PRIORITY_UPDATE + GOAWAY
///   - QPACK RFC 9204 dynamic table insertions, evictions, and out-of-order blocked-stream resolution
///   - Interleaved fragmented QUIC STREAM chunks across 48 concurrent bidi request streams
///   - Multi-frame DATA payloads with content-length verification, trailers, PUSH_PROMISE, CANCEL_PUSH
///   - RFC 9218 priority scheduling (@priority_queue) and GOAWAY graceful drain
///   - Adversarial protocol violation checks (forbidden H2 frames, missing SETTINGS, bad GOAWAY)

fn make_request_headers(
  req_idx : Int,
  epoch : Int,
  body_len : Int,
  urgency : Int,
  incremental : Bool,
) -> Array[HeaderField] {
  let methods = ["GET", "POST", "PUT", "GET", "DELETE", "POST"]
  let method_s = methods[(req_idx + epoch) % methods.length()]
  let paths = [
    "/v3/api/sessions",
    "/v3/telemetry/ingest",
    "/v3/assets/bundle.wasm",
    "/v3/graph/query",
    "/v3/edge/cache/purge",
    "/v3/streams/manifest",
  ]
  let path_s = paths[(req_idx * 3 + epoch) % paths.length()] + "/" + req_idx.to_string()
  let prio_s = if incremental {
    "u=" + urgency.to_string() + ", i"
  } else {
    "u=" + urgency.to_string()
  }
  let headers : Array[HeaderField] = [
    HeaderField::new(":method", method_s),
    HeaderField::new(":scheme", "https"),
    HeaderField::new(":authority", "edge-" + (epoch % 4).to_string() + ".glorp.net"),
    HeaderField::new(":path", path_s),
    HeaderField::new("accept", "*/*"),
    HeaderField::new("accept-encoding", "gzip, deflate, br"),
    HeaderField::new("user-agent", "glorp-h3-client/" + (epoch + 1).to_string() + ".0"),
    HeaderField::new("priority", prio_s),
    HeaderField::new("x-trace-id", "tr-" + epoch.to_string() + "-" + req_idx.to_string()),
  ]
  if body_len > 0 {
    headers.push(HeaderField::new("content-type", "application/json"))
    headers.push(HeaderField::new("content-length", body_len.to_string()))
  }
  headers
}

///|
fn make_payload(seed : UInt64, len : Int) -> Array[Byte] {
  let rng = SplitMix64::new(seed)
  let out : Array[Byte] = Array::make(len, b'\x00')
  let mut i = 0
  while i < len {
    let r = rng.next()
    let mut b = 0
    while b < 8 && i < len {
      out[i] = ((r >> (b * 8)) & 0xffUL).to_byte()
      i = i + 1
      b = b + 1
    }
  }
  out
}

///|
fn append_all(dst : Array[Byte], src : Array[Byte]) -> Unit {
  for i = 0; i < src.length(); i = i + 1 {
    dst.push(src[i])
  }
}

///|
/// Feed `wire` into `mux` on `stream_id` split into realistic uneven QUIC packet fragments.
fn feed_fragmented(
  mux : H3Mux,
  stream_id : UInt64,
  wire : Array[Byte],
  frag_step : Int,
  fin : Bool,
) -> H3ErrorCode {
  let n = wire.length()
  let mut pos = 0
  while pos < n {
    let mut take = frag_step + ((pos * 7 + stream_id.to_int()) % 19)
    if take <= 0 {
      take = 1
    }
    if pos + take > n {
      take = n - pos
    }
    let is_last = pos + take == n
    let chunk = slice_bytes(wire, pos, take)
    let err = mux.on_stream_data(stream_id, chunk, fin && is_last)
    match err {
      H3NoError => ()
      _ => return err
    }
    pos = pos + take
  }
  if n == 0 && fin {
    return mux.on_stream_data(stream_id, [], true)
  }
  H3NoError
}

///|
fn run_epoch(epoch : Int) -> UInt64 {
  let qpack_cap = 2048 + (epoch % 3) * 1024
  let mux = H3Mux::new(true, qpack_cap, 32)
  let peer_qpack = QpackTable::new(qpack_cap)

  // 1. Open peer unidirectional streams:
  //    Stream 2 = Control, Stream 6 = QPACK Encoder, Stream 10 = QPACK Decoder, Stream 14 = GREASE
  let ctrl_wire : Array[Byte] = []
  write_varint_arr(ctrl_wire, UNI_CONTROL)
  append_all(
    ctrl_wire,
    encode_h3_frame(
      Settings([
        { id: SETTING_QPACK_MAX_TABLE_CAPACITY, value: qpack_cap.to_uint64() },
        { id: SETTING_MAX_FIELD_SECTION_SIZE, value: 65536UL },
        { id: SETTING_QPACK_BLOCKED_STREAMS, value: 32UL },
        { id: SETTING_ENABLE_CONNECT_PROTOCOL, value: 1UL },
        // GREASE setting ID (0x1f * 3 + 0x21 = 0x7e)
        { id: 0x7eUL, value: 0xdeadbeefUL },
      ]),
    ),
  )
  append_all(ctrl_wire, encode_h3_frame(MaxPushId(16UL)))
  // GREASE frame on control stream (0x1f * 2 + 0x21 = 0x5f)
  append_all(ctrl_wire, encode_h3_frame(Grease(0x5fUL, [b'\xaa', b'\xbb', b'\xcc', b'\xdd'])))
  ignore(feed_fragmented(mux, 2UL, ctrl_wire, 5, false))

  // Open GREASE unidirectional stream (type 0x21 + 0x1f * 5 = 0xbc) — must be ignored cleanly
  let grease_uni : Array[Byte] = []
  write_varint_arr(grease_uni, 0xbcUL)
  append_all(grease_uni, [b'\x01', b'\x02', b'\x03', b'\x04'])
  ignore(feed_fragmented(mux, 14UL, grease_uni, 3, true))

  // Open QPACK Encoder (stream 6) and QPACK Decoder (stream 10) headers
  let enc_init : Array[Byte] = []
  write_varint_arr(enc_init, UNI_QPACK_ENCODER)
  encode_qpack_set_capacity(enc_init, qpack_cap)
  ignore(feed_fragmented(mux, 6UL, enc_init, 2, false))

  let dec_init : Array[Byte] = []
  write_varint_arr(dec_init, UNI_QPACK_DECODER)
  ignore(feed_fragmented(mux, 10UL, dec_init, 1, false))

  // 2. Synthesize 36 concurrent HTTP/3 bidi request streams (IDs 0, 4, 8, ..., 140)
  //    Deliver some HEADERS *before* their QPACK encoder stream instructions arrive
  //    so the multiplexer genuinely exercises QPACK stream blocking & unblocking!
  let pending_qpack_enc : Array[Byte] = []
  let num_reqs = 36
  let stream_wires : Array[(UInt64, Array[Byte])] = []

  for r = 0; r < num_reqs; r = r + 1 {
    let sid = (r * 4).to_uint64()
    let has_body = r % 3 != 0
    let body_len = if has_body { 128 + ((r * 53 + epoch * 31) % 384) } else { 0 }
    let urgency = (r * 5 + epoch) % 8
    let incremental = (r & 1) == 1
    let req_headers = make_request_headers(r, epoch, body_len, urgency, incremental)

    let (hb, _ric) = peer_qpack.encode_header_block(req_headers, pending_qpack_enc, true)
    let wire : Array[Byte] = []
    append_all(wire, encode_h3_frame(Headers(hb)))

    // Attach PUSH_PROMISE on every 9th request stream
    if r % 9 == 2 {
      let pid = (r / 9).to_uint64()
      let prom_headers : Array[HeaderField] = [
        HeaderField::new(":method", "GET"),
        HeaderField::new(":scheme", "https"),
        HeaderField::new(":authority", "edge-0.glorp.net"),
        HeaderField::new(":path", "/static/preload-" + pid.to_string() + ".js"),
      ]
      let (phb, _) = peer_qpack.encode_header_block(prom_headers, pending_qpack_enc, false)
      append_all(wire, encode_h3_frame(PushPromise(pid, phb)))
    }

    if body_len > 0 {
      // Split payload across 2 DATA frames + optional GREASE frame
      let part1 = body_len / 2
      let part2 = body_len - part1
      let p1 = make_payload(0x1000UL + (epoch * 100 + r).to_uint64(), part1)
      let p2 = make_payload(0x2000UL + (epoch * 100 + r).to_uint64(), part2)
      append_all(wire, encode_h3_frame(Data(p1)))
      if r % 6 == 1 {
        append_all(wire, encode_h3_frame(Grease(0x40UL, [b'\x7f', b'\x80'])))
      }
      append_all(wire, encode_h3_frame(Data(p2)))
    }

    // Add trailers on every 4th request
    if r % 4 == 3 {
      let trailers : Array[HeaderField] = [
        HeaderField::new("x-checksum", "ck-" + r.to_string()),
        HeaderField::new("grpc-status", "0"),
      ]
      let (thb, _) = peer_qpack.encode_header_block(trailers, pending_qpack_enc, false)
      append_all(wire, encode_h3_frame(Headers(thb)))
    }

    stream_wires.push((sid, wire))
  }

  // Phase A: Deliver first half of QPACK encoder stream bytes, then feed first 24 requests
  // (Streams 12..23 will depend on dynamic entries not yet delivered -> BlockedOnQpack!)
  let split_enc = pending_qpack_enc.length() / 2
  let enc_part1 = slice_bytes(pending_qpack_enc, 0, split_enc)
  let enc_part2 = slice_bytes(pending_qpack_enc, split_enc, pending_qpack_enc.length() - split_enc)
  ignore(feed_fragmented(mux, 6UL, enc_part1, 7, false))

  // Deliver interleaved fragmented chunks across streams 0..23
  for r = 0; r < 24; r = r + 1 {
    let (sid, wire) = stream_wires[r]
    // Leave streams 20..23 half-open (fin=false) so they test GOAWAY graceful drain!
    let send_fin = r < 20
    ignore(feed_fragmented(mux, sid, wire, 13, send_fin))
  }

  // Send RFC 9218 PRIORITY_UPDATE frames & CANCEL_PUSH on control stream
  let ctrl_upd : Array[Byte] = []
  append_all(
    ctrl_upd,
    encode_h3_frame(PriorityUpdateRequest(8UL, { urgency: 0, incremental: true })),
  )
  append_all(
    ctrl_upd,
    encode_h3_frame(PriorityUpdateRequest(40UL, { urgency: 1, incremental: false })),
  )
  append_all(ctrl_upd, encode_h3_frame(CancelPush(1UL)))
  ignore(feed_fragmented(mux, 2UL, ctrl_upd, 4, false))

  // Reset one blocked stream (stream 76) to exercise Stream Cancellation on decoder stream
  mux.reset_stream(76UL, H3ErrorCode::H3RequestCancelled.to_wire())

  // Phase B: Deliver remaining QPACK encoder stream bytes -> unblocks all waiting streams!
  ignore(feed_fragmented(mux, 6UL, enc_part2, 9, false))

  // Flush first batch of priority-scheduled HTTP/3 responses
  let sent1 = mux.flush_scheduled_responses(12)

  // Feed QPACK decoder stream feedback back to mux's local QPACK encoder
  let dec_fb : Array[Byte] = []
  encode_qpack_section_ack(dec_fb, 0)
  encode_qpack_section_ack(dec_fb, 4)
  if mux.qpack_encoder.insert_count > 0 {
    encode_qpack_insert_count_inc(dec_fb, mux.qpack_encoder.insert_count)
  }
  ignore(feed_fragmented(mux, 10UL, dec_fb, 2, false))

  // Phase C: Initiate GOAWAY graceful drain at stream_id = 104 (allows 0..100, rejects >= 104)
  ignore(mux.initiate_goaway(104UL))

  // Deliver remaining requests 24..35:
  //   - r=24,25 (sid=96, 100) < 104 -> ACCEPTED during drain
  //   - r=26..35 (sid=104..140) >= 104 -> REJECTED with H3RequestRejected
  let mut rejected_after_goaway = 0
  for r = 24; r < num_reqs; r = r + 1 {
    let (sid, wire) = stream_wires[r]
    match feed_fragmented(mux, sid, wire, 17, true) {
      H3RequestRejected => rejected_after_goaway = rejected_after_goaway + 1
      _ => ()
    }
  }

  // Finish the half-open in-flight streams 20..23 (sid=80, 84, 88, 92) with final DATA + FIN
  for r = 20; r < 24; r = r + 1 {
    let sid = (r * 4).to_uint64()
    ignore(mux.on_stream_data(sid, [], true))
  }

  // Receive peer GOAWAY narrowing from 120 down to 104
  let peer_ga : Array[Byte] = []
  append_all(peer_ga, encode_h3_frame(GoAway(120UL)))
  append_all(peer_ga, encode_h3_frame(GoAway(104UL)))
  ignore(feed_fragmented(mux, 2UL, peer_ga, 3, false))

  // Drain all remaining scheduled responses
  let sent2 = mux.flush_scheduled_responses(64)
  let remaining_active = mux.active_request_count()

  // Phase D: Adversarial RFC 9114 protocol conformance checks on a fresh probe mux
  let probe = H3Mux::new(true, 512, 4)
  // 1. Control stream missing SETTINGS as first frame -> H3MissingSettings
  let bad_ctrl : Array[Byte] = []
  write_varint_arr(bad_ctrl, UNI_CONTROL)
  append_all(bad_ctrl, encode_h3_frame(GoAway(0UL)))
  let e1 = probe.on_stream_data(2UL, bad_ctrl, false)
  // 2. Forbidden HTTP/2 PRIORITY frame (0x02) on request stream -> H3FrameUnexpected
  let bad_h2 : Array[Byte] = []
  write_varint_arr(bad_h2, 0x02UL)
  write_varint_arr(bad_h2, 2UL)
  bad_h2.push(b'\x00')
  bad_h2.push(b'\x00')
  let e2 = probe.on_stream_data(0UL, bad_h2, true)
  // 3. Duplicate control stream -> H3StreamCreationError
  let dup_ctrl : Array[Byte] = []
  write_varint_arr(dup_ctrl, UNI_CONTROL)
  let e3 = probe.on_stream_data(6UL, dup_ctrl, false)
  // 4. Closing critical control stream -> H3ClosedCriticalStream
  let e4 = probe.on_stream_data(2UL, [], true)

  let mut h = mux.digest()
  h = fnv1a_int(h, sent1)
  h = fnv1a_int(h, sent2)
  h = fnv1a_int(h, rejected_after_goaway)
  h = fnv1a_int(h, remaining_active)
  h = fnv1a_u64(h, e1.to_wire())
  h = fnv1a_u64(h, e2.to_wire())
  h = fnv1a_u64(h, e3.to_wire())
  h = fnv1a_u64(h, e4.to_wire())
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut acc = fnv1a_init()
  for epoch = 0; epoch < 6; epoch = epoch + 1 {
    acc = fnv1a_u64(acc, run_epoch(epoch))
  }
  acc
}
