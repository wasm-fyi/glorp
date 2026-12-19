///|
/// Streaming L7 DPI Aho-Corasick WasmGC Automaton Benchmark

fn make_flow_payload(idx : Int, epoch : Int) -> Array[Byte] {
  let hosts = [
    "api.glorp.net", "cdn.cloudflare.com", "vault.internal.lan",
    "grpc.payments.io", "auth.enterprise.org", "edge.telemetry.dev",
  ]
  let host = hosts[(idx + epoch) % hosts.length()]
  let kind = (idx + epoch) % 8
  match kind {
    0 => build_tls_client_hello(host, "h2")
    1 =>
      ascii_bytes(
        "GET /v3/assets/index.html HTTP/1.1\r\nHost: " +
        host +
        "\r\nUser-Agent: glorp-client/3.0\r\nUpgrade: websocket\r\n\r\n",
      )
    2 =>
      ascii_bytes(
        "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\nPOST /grpc.Health/Check HTTP/1.1\r\nHost: " +
        host +
        "\r\nContent-Type: application/grpc\r\nte: trailers\r\n\r\n",
      )
    3 =>
      ascii_bytes(
        "SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13\r\ncurve25519-sha256,ssh-ed25519,diffie-hellman-group14-sha256\r\n",
      )
    4 =>
      concat_bytes([
        [b'\x13'],
        ascii_bytes("BitTorrent protocol"),
        [b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x10', b'\x00', b'\x05'],
        ascii_bytes("0123456789abcdef0123-TR4030-987654321098"),
      ])
    5 =>
      concat_bytes([
        [b'\x10', b'\x18', b'\x00', b'\x04'],
        ascii_bytes("MQTT"),
        [b'\x04', b'\xc2', b'\x00', b'\x3c'],
        ascii_bytes("client-" + idx.to_string()),
      ])
    6 =>
      ascii_bytes(
        "*3\r\n$3\r\nSET\r\n$8\r\nsess:" +
        (100 + idx).to_string() +
        "\r\n$4\r\ntrue\r\n+OK\r\n",
      )
    _ =>
      ascii_bytes(
        "220 mx.glorp.net ESMTP\r\nEHLO relay-" +
        idx.to_string() +
        ".glorp.net\r\nSTARTTLS\r\nMAIL FROM:<ops@glorp.net>\r\n",
      )
  }
}

///|
fn run_dpi_epoch(epoch : Int) -> UInt64 {
  let engine = DpiEngine::new()
  let num_flows = 48
  let payloads : Array[Array[Byte]] = []
  let offsets : Array[Int] = Array::make(num_flows, 0)
  for f = 0; f < num_flows; f = f + 1 {
    payloads.push(make_flow_payload(f, epoch))
  }

  // Feed interleaved irregular small TCP chunks (5..13 bytes) to stress cross-boundary AC links
  let mut active = true
  let mut round = 0
  while active {
    active = false
    for f = 0; f < num_flows; f = f + 1 {
      let off = offsets[f]
      let p = payloads[f]
      if off < p.length() {
        active = true
        let step = 5 + ((f * 3 + round + epoch) % 9)
        let end = if off + step < p.length() { off + step } else { p.length() }
        let chunk : Array[Byte] = Array::make(end - off, b'\x00')
        for k = off; k < end; k = k + 1 {
          chunk[k - off] = p[k]
        }
        let fid = ((epoch + 1).to_uint64() << 32) | f.to_uint64()
        ignore(engine.feed_packet(fid, chunk))
        offsets[f] = end
      }
    }
    round = round + 1
  }

  let mut h = fnv1a_init()
  h = fnv1a_int(h, engine.automaton.all_nodes.length())
  h = fnv1a_int(h, engine.flow_ids.length())
  for i = 0; i < engine.flow_ids.length(); i = i + 1 {
    let fid = engine.flow_ids[i]
    match engine.flows.get(fid) {
      Some(st) => {
        h = fnv1a_u64(h, fid)
        h = fnv1a_int(h, l7_proto_id(st.verdict))
        h = fnv1a_int(h, st.total_hits)
        h = fnv1a_int(h, st.split_boundary_hits)
        h = fnv1a_string(h, st.extracted_meta)
      }
      None => ()
    }
  }
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut acc = fnv1a_init()
  for epoch = 0; epoch < 5; epoch = epoch + 1 {
    acc = fnv1a_u64(acc, run_dpi_epoch(epoch))
  }
  acc
}
