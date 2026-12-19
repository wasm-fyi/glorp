pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL

  // 1. KEXINIT negotiation rounds
  let pairs = build_kex_pairs()
  for i = 0; i < pairs.length(); i = i + 1 {
    let (c_bytes, s_bytes) = pairs[i]
    match (parse_kexinit(c_bytes, 0, c_bytes.length()), parse_kexinit(s_bytes, 0, s_bytes.length())) {
      (Some(ck), Some(sk)) => {
        match negotiate_kexinit(ck, sk) {
          Some(suite) => {
            hash = hash_bytes(hash, suite.kex)
            hash = hash_bytes(hash, suite.host_key)
            hash = hash_bytes(hash, suite.enc_c2s)
            hash = hash_bytes(hash, suite.mac_c2s)
            hash = hash_bytes(hash, suite.comp_c2s)
            let flags = (if suite.ext_info_requested { 1UL } else { 0UL }) |
                        (if suite.kex_strict { 2UL } else { 0UL }) |
                        (if suite.guess_valid { 4UL } else { 0UL })
            hash = (hash ^ flags) * 1099511628211UL
          }
          None => hash = (hash ^ 0xBAD1UL) * 1099511628211UL
        }
      }
      _ => hash = (hash ^ 0xBAD2UL) * 1099511628211UL
    }
  }

  // 2. Chunked TCP stream framing & multiplexed channel execution (8-byte and 16-byte cipher blocks)
  let configs : Array[(Int, Int)] = [(8, 8), (16, 8)]
  for cfg = 0; cfg < configs.length(); cfg = cfg + 1 {
    let (bs, mac_len) = configs[cfg]
    let wire = build_session_stream(bs, mac_len == 8)
    let framer = StreamFramer::new(bs, mac_len)
    let mux = ChannelMux::new()

    let mut pos = 0
    let mut step = 0
    let mut parsed_count = 0
    let mut mac_ok_count = 0

    while pos < wire.length() {
      let chunk_sz = 37 + (step * 29) % 193
      let take = if pos + chunk_sz > wire.length() { wire.length() - pos } else { chunk_sz }
      framer.feed(wire, pos, take)
      pos = pos + take
      step = step + 1

      while true {
        match framer.next_packet() {
          Incomplete => break
          Invalid(code) => {
            hash = (hash ^ code.to_uint64()) * 1099511628211UL
            break
          }
          Ready(pkt, consumed) => {
            parsed_count = parsed_count + 1
            if pkt.mac_ok {
              mac_ok_count = mac_ok_count + 1
            }
            hash = (hash ^ pkt.msg_type.to_uint64()) * 1099511628211UL
            hash = (hash ^ pkt.padding_len.to_uint64()) * 1099511628211UL
            hash = (hash ^ consumed.to_uint64()) * 1099511628211UL
            if pkt.msg_type >= 90 && pkt.msg_type <= 99 {
              let _ = mux.handle_payload(framer.buf, pkt.payload_start, pkt.payload_end)
            }
          }
        }
      }
    }

    hash = (hash ^ parsed_count.to_uint64()) * 1099511628211UL
    hash = (hash ^ mac_ok_count.to_uint64()) * 1099511628211UL
    hash = (hash ^ mux.total_requests.to_uint64()) * 1099511628211UL
    hash = (hash ^ mux.window_underflows.to_uint64()) * 1099511628211UL
    hash = (hash ^ mux.digest) * 1099511628211UL
  }

  hash
}
