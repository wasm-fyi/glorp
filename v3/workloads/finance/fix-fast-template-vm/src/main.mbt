fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x = x ^ (x >> 31)
  x
}

fn hash_field_value(h_in : UInt64, fv : FieldValue) -> UInt64 {
  let mut h = h_in
  match fv {
    VNull => h = mix64(h, 0x1111UL)
    VUInt(u) => h = mix64(h, u)
    VInt(i) => h = mix64(h, i.reinterpret_as_uint64())
    VDecimal(e, m) => {
      h = mix64(h, e.reinterpret_as_uint64())
      h = mix64(h, m.reinterpret_as_uint64())
    }
    VBytes(bs) => {
      for k = 0; k < bs.length(); k = k + 1 {
        h = mix64(h, bs[k].to_uint64())
      }
    }
  }
  h
}

/// Encodes a batch of 120 realistic FAST market data packets (Templates 101, 102, 103).
fn build_encoded_packets() -> Array[Bytes] {
  let packets : Array[Bytes] = []
  let mut prev_tid = -1
  let mut prev_px_m : Int64 = 0L
  let mut prev_sz : Int64 = 0L
  let mut prev_bid_m : Int64 = 0L
  let mut prev_ask_m : Int64 = 0L
  let mut prev_sec_id = 0UL
  let mut prev_action = 99UL

  for pkt = 0; pkt < 120; pkt = pkt + 1 {
    let buf = Buffer()
    let mode = pkt % 5
    if mode == 0 || mode == 1 || mode == 2 {
      // Template 101: MDIncrementalRefresh with 2 MDEntries
      let tid_bit = if prev_tid != 101 { 0x40U } else { 0x00U }
      // MsgSeqNum & SendingTime increment implicitly when pmap bits = 0 (set on pkt 0)
      let seq_bit = if pkt == 0 { 0x20U } else { 0x00U }
      let time_bit = if pkt == 0 { 0x10U } else { 0x00U }
      buf.write_byte((0x80U | tid_bit | seq_bit | time_bit).to_byte())
      if tid_bit != 0U {
        write_stop_uint64(buf, 101UL)
        prev_tid = 101
      }
      if seq_bit != 0U {
        write_stop_uint64(buf, 1000UL)
      }
      if time_bit != 0U {
        write_stop_uint64(buf, 1700000000000UL)
      }

      // Sequence length = 2
      write_stop_uint64(buf, 2UL)
      for entry = 0; entry < 2; entry = entry + 1 {
        let action = ((pkt + entry) % 3).to_uint64()
        let sec_id = 5000UL + ((pkt / 4) % 6).to_uint64()
        let act_bit = if action != prev_action { 0x40U } else { 0x00U }
        let sec_bit = if sec_id != prev_sec_id { 0x20U } else { 0x00U }
        let num_ord_bit = if (entry & 1) == 1 { 0x10U } else { 0x00U }
        buf.write_byte((0x80U | act_bit | sec_bit | num_ord_bit).to_byte())
        if act_bit != 0U {
          write_stop_uint64(buf, action)
          prev_action = action
        }
        if sec_bit != 0U {
          write_stop_uint64(buf, sec_id)
          prev_sec_id = sec_id
        }

        // MDEntryPx delta (mantissa delta around 525000)
        let target_px_m = 525000L + ((pkt * 13 + entry * 7) % 90).to_int64() * 25L
        write_stop_int64(buf, 0L) // delta exp
        write_stop_int64(buf, target_px_m - prev_px_m)
        prev_px_m = target_px_m

        // MDEntrySize optional delta
        let target_sz = 10L + ((pkt * 3 + entry * 5) % 40).to_int64()
        let d_sz = target_sz - prev_sz
        // nullable int64 encoding: >=0 shifted +1
        let enc_sz = if d_sz >= 0L { d_sz + 1L } else { d_sz }
        write_stop_int64(buf, enc_sz)
        prev_sz = target_sz

        if num_ord_bit != 0U {
          write_stop_uint64(buf, (2 + (pkt % 7)).to_uint64() + 1UL)
        }
      }
    } else if mode == 3 {
      // Template 102: MDSnapshotFullRefresh
      let tid_bit = if prev_tid != 102 { 0x40U } else { 0x00U }
      let sym_bit = 0x20U // Tail update on Symbol
      let rpt_bit = if pkt == 3 { 0x10U } else { 0x00U }
      buf.write_byte((0x80U | tid_bit | sym_bit | rpt_bit).to_byte())
      if tid_bit != 0U {
        write_stop_uint64(buf, 102UL)
        prev_tid = 102
      }
      let tail_sym = if (pkt % 2) == 0 { b"H7" } else { b"M7" }
      write_ascii(buf, tail_sym)
      if rpt_bit != 0U {
        write_stop_uint64(buf, 10UL)
      }
      let bid_m = 524900L + (pkt % 17).to_int64() * 25L
      let ask_m = bid_m + 25L
      write_stop_int64(buf, 0L)
      write_stop_int64(buf, bid_m - prev_bid_m)
      prev_bid_m = bid_m
      write_stop_int64(buf, 0L)
      write_stop_int64(buf, ask_m - prev_ask_m)
      prev_ask_m = ask_m
    } else {
      // Template 103: SecurityDefinition
      let tid_bit = if prev_tid != 103 { 0x40U } else { 0x00U }
      buf.write_byte((0x80U | tid_bit).to_byte())
      if tid_bit != 0U {
        write_stop_uint64(buf, 103UL)
        prev_tid = 103
      }
      // Symbol delta: sub_len=0 + suffix on first, sub_len=1 + digit on subsequent
      if pkt == 4 {
        write_stop_int64(buf, 0L)
        write_ascii(buf, b"NQZ6")
      } else {
        write_stop_int64(buf, 1L)
        let digit = (48 + (pkt % 10)).to_byte()
        let arr : Array[Byte] = [digit]
        write_ascii(buf, Bytes::from_array(arr))
      }
    }
    packets.push(buf.to_bytes())
  }

  // Append 3 deliberately malformed frames to exercise Wasm 3.0 exception handling
  packets.push(b"\xC0\xFF") // Unknown template ID 127
  packets.push(b"\xC0\xE5\x01\x02") // Truncated stop-bit / UnexpectedEof
  packets.push(b"\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09") // InvalidPresenceMap (>8 bytes without stop bit)
  packets
}

pub fn benchmark() -> UInt64 {
  let vm = FastVm::new()
  let packets = build_encoded_packets()

  let mut h = 14695981039346656037UL
  let mut ok_count = 0
  let mut err_count = 0

  for i = 0; i < packets.length(); i = i + 1 {
    let reader = WireReader::new(packets[i])
    try {
      let msg = vm.decode_message(reader)
      ok_count = ok_count + 1
      h = mix64(h, msg.template_id.to_uint64())
      for j = 0; j < msg.fields.length(); j = j + 1 {
        h = mix64(h, msg.fields[j].id.to_uint64())
        h = hash_field_value(h, msg.fields[j].val)
      }
      for r = 0; r < msg.seq_items.length(); r = r + 1 {
        let row = msg.seq_items[r]
        for c = 0; c < row.length(); c = c + 1 {
          h = mix64(h, row[c].id.to_uint64())
          h = hash_field_value(h, row[c].val)
        }
      }
    } catch {
      UnexpectedEof => {
        err_count = err_count + 1
        h = mix64(h, 0xE001UL)
      }
      OverlongStopBit => {
        err_count = err_count + 1
        h = mix64(h, 0xE002UL)
      }
      MissingRequiredField(fid) => {
        err_count = err_count + 1
        h = mix64(h, 0xE003UL ^ fid.to_uint64())
      }
      InvalidPresenceMap => {
        err_count = err_count + 1
        h = mix64(h, 0xE004UL)
      }
      UnknownTemplate(tid) => {
        err_count = err_count + 1
        h = mix64(h, 0xE005UL ^ tid.to_uint64())
      }
      DictionaryTypeMismatch(fid) => {
        err_count = err_count + 1
        h = mix64(h, 0xE006UL ^ fid.to_uint64())
      }
    }
  }

  h = mix64(h, ok_count.to_uint64())
  h = mix64(h, err_count.to_uint64())
  h
}
