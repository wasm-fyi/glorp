///|
/// L7 DPI Signature Rule Database & Protocol Frame Builders

pub fn ascii_bytes(s : String) -> Array[Byte] {
  let out : Array[Byte] = Array::make(s.length(), b'\x00')
  for i = 0; i < s.length(); i = i + 1 {
    out[i] = (s[i].to_int() & 0xff).to_byte()
  }
  out
}

///|
pub fn build_dpi_automaton() -> AcAutomaton {
  let ac = AcAutomaton::new()
  let add_str = fn(rid : Int, proto : L7Proto, w : Int, s : String) {
    ac.add_pattern(ascii_bytes(s), rid, proto, w, s)
  }

  // TLS record headers & ALPN / SNI signatures
  ac.add_pattern([b'\x16', b'\x03', b'\x01'], 101, ProtoTls, 40, "tls10-ch")
  ac.add_pattern([b'\x16', b'\x03', b'\x03'], 102, ProtoTls, 45, "tls12-ch")
  ac.add_pattern([b'\x16', b'\x03', b'\x04'], 103, ProtoTls, 45, "tls13-ch")
  add_str(104, ProtoTls, 25, "http/1.1")
  ac.add_pattern([b'\x02', b'h', b'2'], 105, ProtoTls, 30, "alpn-h2")
  add_str(106, ProtoTls, 20, "spdy/3")
  add_str(107, ProtoTls, 20, "dot")

  // HTTP/1.1 & WebSocket
  add_str(201, ProtoHttp, 35, "GET /")
  add_str(202, ProtoHttp, 35, "POST /")
  add_str(203, ProtoHttp, 35, "PUT /")
  add_str(204, ProtoHttp, 35, "DELETE /")
  add_str(205, ProtoHttp, 40, " HTTP/1.1\r\n")
  add_str(206, ProtoHttp, 25, "Host: ")
  add_str(207, ProtoHttp, 20, "User-Agent: ")
  add_str(208, ProtoHttp, 30, "Upgrade: websocket")
  add_str(209, ProtoHttp, 20, "Transfer-Encoding: chunked")
  add_str(210, ProtoHttp, 20, "X-Forwarded-For: ")

  // HTTP/2 & gRPC
  add_str(301, ProtoHttp2Grpc, 60, "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n")
  add_str(302, ProtoHttp2Grpc, 50, "application/grpc")
  add_str(303, ProtoHttp2Grpc, 35, "grpc-encoding:")
  add_str(304, ProtoHttp2Grpc, 30, "te: trailers")

  // SSH
  add_str(401, ProtoSsh, 55, "SSH-2.0-OpenSSH")
  add_str(402, ProtoSsh, 55, "SSH-2.0-dropbear")
  add_str(403, ProtoSsh, 55, "SSH-2.0-libssh")
  add_str(404, ProtoSsh, 45, "SSH-2.0-")
  add_str(405, ProtoSsh, 30, "curve25519-sha256")
  add_str(406, ProtoSsh, 25, "ssh-ed25519")
  add_str(407, ProtoSsh, 25, "diffie-hellman-group")

  // BitTorrent & DHT
  ac.add_pattern(
    concat_bytes([[b'\x13'], ascii_bytes("BitTorrent protocol")]),
    501,
    ProtoBitTorrent,
    70,
    "bt-handshake",
  )
  add_str(502, ProtoBitTorrent, 55, "d1:ad2:id20:")
  add_str(503, ProtoBitTorrent, 55, "d1:rd2:id20:")
  add_str(504, ProtoBitTorrent, 35, "info_hash=")
  add_str(505, ProtoBitTorrent, 30, "peer_id=")
  add_str(506, ProtoBitTorrent, 30, "/announce?")

  // MQTT
  add_str(601, ProtoMqtt, 55, "MQTT")
  add_str(602, ProtoMqtt, 55, "MQIsdp")

  // Redis RESP
  add_str(701, ProtoRedis, 45, "*3\r\n$3\r\nSET\r\n")
  add_str(702, ProtoRedis, 45, "*2\r\n$3\r\nGET\r\n")
  add_str(703, ProtoRedis, 25, "+OK\r\n")
  add_str(704, ProtoRedis, 25, "-ERR ")

  // SMTP
  add_str(801, ProtoSmtp, 45, "EHLO ")
  add_str(802, ProtoSmtp, 45, "MAIL FROM:<")
  add_str(803, ProtoSmtp, 45, "RCPT TO:<")
  add_str(804, ProtoSmtp, 35, "STARTTLS\r\n")

  // DoH / DNS
  add_str(901, ProtoDns, 45, "/dns-query")
  add_str(902, ProtoDns, 45, "application/dns-message")

  ac.compile()
  ac
}

///|
pub fn concat_bytes(parts : Array[Array[Byte]]) -> Array[Byte] {
  let out : Array[Byte] = []
  for i = 0; i < parts.length(); i = i + 1 {
    let p = parts[i]
    for j = 0; j < p.length(); j = j + 1 {
      out.push(p[j])
    }
  }
  out
}

///|
/// Build a realistic TLS 1.2/1.3 ClientHello with SNI & ALPN extensions.
pub fn build_tls_client_hello(sni : String, alpn : String) -> Array[Byte] {
  let buf = @buffer.Buffer(capacity=192)
  let sni_b = ascii_bytes(sni)
  let alpn_b = ascii_bytes(alpn)
  // SNI extension (0x0000)
  let sni_ext : Array[Byte] = []
  let sni_list_len = 3 + sni_b.length()
  let sni_ext_len = 2 + sni_list_len
  sni_ext.push(b'\x00')
  sni_ext.push(b'\x00')
  sni_ext.push(((sni_ext_len >> 8) & 0xff).to_byte())
  sni_ext.push((sni_ext_len & 0xff).to_byte())
  sni_ext.push(((sni_list_len >> 8) & 0xff).to_byte())
  sni_ext.push((sni_list_len & 0xff).to_byte())
  sni_ext.push(b'\x00') // host_name
  sni_ext.push(((sni_b.length() >> 8) & 0xff).to_byte())
  sni_ext.push((sni_b.length() & 0xff).to_byte())
  for i = 0; i < sni_b.length(); i = i + 1 {
    sni_ext.push(sni_b[i])
  }
  // ALPN extension (0x0010)
  let alpn_ext : Array[Byte] = []
  let alpn_list_len = 1 + alpn_b.length()
  let alpn_ext_len = 2 + alpn_list_len
  alpn_ext.push(b'\x00')
  alpn_ext.push(b'\x10')
  alpn_ext.push(((alpn_ext_len >> 8) & 0xff).to_byte())
  alpn_ext.push((alpn_ext_len & 0xff).to_byte())
  alpn_ext.push(((alpn_list_len >> 8) & 0xff).to_byte())
  alpn_ext.push((alpn_list_len & 0xff).to_byte())
  alpn_ext.push((alpn_b.length() & 0xff).to_byte())
  for i = 0; i < alpn_b.length(); i = i + 1 {
    alpn_ext.push(alpn_b[i])
  }

  let ext_total = sni_ext.length() + alpn_ext.length()
  // Handshake body: ver(2) + random(32) + sid_len(1) + cs_len(2) + cs(4) + comp(2) + ext_len(2) + exts
  let hs_body_len = 2 + 32 + 1 + 2 + 4 + 2 + 2 + ext_total
  let rec_len = 4 + hs_body_len

  // TLS Record Header: Handshake (0x16), TLS 1.0 (0x0301)
  buf.write_byte(b'\x16')
  buf.write_byte(b'\x03')
  buf.write_byte(b'\x01')
  buf.write_byte(((rec_len >> 8) & 0xff).to_byte())
  buf.write_byte((rec_len & 0xff).to_byte())

  // Handshake: ClientHello (0x01)
  buf.write_byte(b'\x01')
  buf.write_byte(((hs_body_len >> 16) & 0xff).to_byte())
  buf.write_byte(((hs_body_len >> 8) & 0xff).to_byte())
  buf.write_byte((hs_body_len & 0xff).to_byte())
  // Client version TLS 1.2 (0x0303)
  buf.write_byte(b'\x03')
  buf.write_byte(b'\x03')
  // 32 bytes random
  for i = 0; i < 32; i = i + 1 {
    buf.write_byte(((i * 19 + 7) & 0xff).to_byte())
  }
  // Session ID len = 0
  buf.write_byte(b'\x00')
  // Cipher suites (2 suites = 4 bytes)
  buf.write_byte(b'\x00')
  buf.write_byte(b'\x04')
  buf.write_byte(b'\x13')
  buf.write_byte(b'\x01') // TLS_AES_128_GCM_SHA256
  buf.write_byte(b'\xc0')
  buf.write_byte(b'\x2f') // TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256
  // Compression methods (1 = null)
  buf.write_byte(b'\x01')
  buf.write_byte(b'\x00')
  // Extensions length
  buf.write_byte(((ext_total >> 8) & 0xff).to_byte())
  buf.write_byte((ext_total & 0xff).to_byte())
  for i = 0; i < sni_ext.length(); i = i + 1 {
    buf.write_byte(sni_ext[i])
  }
  for i = 0; i < alpn_ext.length(); i = i + 1 {
    buf.write_byte(alpn_ext[i])
  }
  buf.to_bytes().to_array()
}
