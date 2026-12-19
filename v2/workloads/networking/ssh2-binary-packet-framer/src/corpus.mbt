fn build_kexinit_payload(
  seed : UInt64,
  kex : String,
  hk : String,
  enc : String,
  mac : String,
  comp : String,
  first_follows : Bool
) -> Array[Byte] {
  let out : Array[Byte] = Array(capacity=512)
  out.push((20).to_byte())
  let mut x = seed
  for _i = 0; _i < 16; _i = _i + 1 {
    x = x ^ (x << 13)
    x = x ^ (x >> 7)
    x = x ^ (x << 17)
    out.push((x & 0xFFUL).to_byte())
  }
  write_ssh_ascii(out, kex)
  write_ssh_ascii(out, hk)
  write_ssh_ascii(out, enc)
  write_ssh_ascii(out, enc)
  write_ssh_ascii(out, mac)
  write_ssh_ascii(out, mac)
  write_ssh_ascii(out, comp)
  write_ssh_ascii(out, comp)
  write_ssh_ascii(out, "")
  write_ssh_ascii(out, "")
  out.push(if first_follows { (1).to_byte() } else { (0).to_byte() })
  write_u32_be(out, 0U)
  out
}

pub fn build_kex_pairs() -> Array[(Array[Byte], Array[Byte])] {
  let pairs : Array[(Array[Byte], Array[Byte])] = []
  let c1 = build_kexinit_payload(
    0x1122334455667788UL,
    "sntrup761x25519-sha512@openssh.com,curve25519-sha256,ecdh-sha2-nistp256,ext-info-c,kex-strict-c-v00@openssh.com",
    "ssh-ed25519,rsa-sha2-512,rsa-sha2-256",
    "chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-ctr",
    "hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,hmac-sha2-256",
    "none,zlib@openssh.com",
    true
  )
  let s1 = build_kexinit_payload(
    0x8877665544332211UL,
    "curve25519-sha256,ecdh-sha2-nistp256,diffie-hellman-group14-sha256,kex-strict-s-v00@openssh.com",
    "rsa-sha2-512,ssh-ed25519",
    "aes256-gcm@openssh.com,aes256-ctr,chacha20-poly1305@openssh.com",
    "hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com",
    "zlib@openssh.com,none",
    false
  )
  pairs.push((c1, s1))

  let c2 = build_kexinit_payload(
    0xCAFEBABEDEADBEEFUL,
    "curve25519-sha256,ecdh-sha2-nistp384,ext-info-c",
    "ssh-ed25519,ecdsa-sha2-nistp256",
    "aes128-gcm@openssh.com,aes256-gcm@openssh.com",
    "hmac-sha2-256,hmac-sha2-512",
    "none",
    true
  )
  let s2 = build_kexinit_payload(
    0x0102030405060708UL,
    "curve25519-sha256,diffie-hellman-group16-sha512",
    "ssh-ed25519,rsa-sha2-256",
    "aes256-gcm@openssh.com,aes128-gcm@openssh.com",
    "hmac-sha2-512,hmac-sha2-256",
    "none",
    false
  )
  pairs.push((c2, s2))
  pairs
}

pub fn build_session_stream(block_size : Int, with_mac : Bool) -> Array[Byte] {
  let stream : Array[Byte] = Array(capacity=16384)
  let mut seq = 0U

  let pairs = build_kex_pairs()
  for p = 0; p < pairs.length(); p = p + 1 {
    let (cp, _sp) = pairs[p]
    let pkt = frame_ssh_packet(cp, block_size, seq, with_mac, 0xA001UL + p.to_uint64())
    for i = 0; i < pkt.length(); i = i + 1 {
      stream.push(pkt[i])
    }
    seq = seq + 1U
  }

  // Open 8 multiplexed channels
  for ch = 0; ch < 8; ch = ch + 1 {
    let p : Array[Byte] = []
    p.push((90).to_byte())
    write_ssh_ascii(p, if ch % 2 == 0 { "session" } else { "direct-tcpip" })
    write_u32_be(p, (100 + ch).reinterpret_as_uint())
    write_u32_be(p, 131072U)
    write_u32_be(p, 32768U)
    let pkt = frame_ssh_packet(p, block_size, seq, with_mac, 0xB000UL + ch.to_uint64())
    for i = 0; i < pkt.length(); i = i + 1 {
      stream.push(pkt[i])
    }
    seq = seq + 1U

    let req : Array[Byte] = []
    req.push((98).to_byte())
    write_u32_be(req, ch.reinterpret_as_uint())
    write_ssh_ascii(req, if ch % 2 == 0 { "exec" } else { "pty-req" })
    req.push((1).to_byte())
    let rpkt = frame_ssh_packet(req, block_size, seq, with_mac, 0xC000UL + ch.to_uint64())
    for i = 0; i < rpkt.length(); i = i + 1 {
      stream.push(rpkt[i])
    }
    seq = seq + 1U
  }

  // Interleaved channel data, extended data, and window adjustments
  for step = 0; step < 64; step = step + 1 {
    let ch = (step % 8).reinterpret_as_uint()
    let data_len = 256 + (step % 5) * 192
    let dp : Array[Byte] = Array(capacity=data_len + 16)
    if step % 9 == 0 {
      dp.push((95).to_byte())
      write_u32_be(dp, ch)
      write_u32_be(dp, 1U)
    } else {
      dp.push((94).to_byte())
      write_u32_be(dp, ch)
    }
    write_u32_be(dp, data_len.reinterpret_as_uint())
    for k = 0; k < data_len; k = k + 1 {
      dp.push(((step * 31 + k * 17) & 0xFF).to_byte())
    }
    let pkt = frame_ssh_packet(dp, block_size, seq, with_mac, 0xD000UL + step.to_uint64())
    for i = 0; i < pkt.length(); i = i + 1 {
      stream.push(pkt[i])
    }
    seq = seq + 1U

    if step % 6 == 5 {
      let wp : Array[Byte] = []
      wp.push((93).to_byte())
      write_u32_be(wp, ch)
      write_u32_be(wp, 32768U)
      let wpkt = frame_ssh_packet(wp, block_size, seq, with_mac, 0xE000UL + step.to_uint64())
      for i = 0; i < wpkt.length(); i = i + 1 {
        stream.push(wpkt[i])
      }
      seq = seq + 1U
    }
  }

  // EOF & Close channels
  for ch = 0; ch < 8; ch = ch + 1 {
    let eof : Array[Byte] = []
    eof.push((96).to_byte())
    write_u32_be(eof, ch.reinterpret_as_uint())
    let epkt = frame_ssh_packet(eof, block_size, seq, with_mac, 0xF000UL + ch.to_uint64())
    for i = 0; i < epkt.length(); i = i + 1 {
      stream.push(epkt[i])
    }
    seq = seq + 1U

    let cls : Array[Byte] = []
    cls.push((97).to_byte())
    write_u32_be(cls, ch.reinterpret_as_uint())
    let cpkt = frame_ssh_packet(cls, block_size, seq, with_mac, 0xF800UL + ch.to_uint64())
    for i = 0; i < cpkt.length(); i = i + 1 {
      stream.push(cpkt[i])
    }
    seq = seq + 1U
  }

  stream
}
