///|
fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let next = state + 0x9e3779b97f4a7c15UL
  let mut z = next
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  (z ^ (z >> 31), next)
}

///|
fn gen_bytes(rng : UInt64, len : Int) -> (Bytes, UInt64) {
  let arr : Array[Byte] = Array::make(len, b'\x00')
  let mut st = rng
  for i = 0; i < len; i = i + 1 {
    let (v, next) = splitmix64(st)
    st = next
    arr[i] = (v & 0xFFUL).to_int().to_byte()
  }
  (Bytes::from_array(arr), st)
}

///|
fn build_otp_message(idx : Int, rng : UInt64) -> (ErlTerm, ErlTerm, UInt64) {
  let mut st = rng
  let node_a = "alpha_node@10.0.0.1"
  let node_b = "beta_node@10.0.0.2"
  let pid_a = NewPid(node_a, (100 + idx).reinterpret_as_uint(), 17U, 3U)
  let pid_b = NewPid(node_b, (500 + idx).reinterpret_as_uint(), 9U, 2U)
  let mref = NewerReference(node_a, 3U, [
    (0xAABB0000 + idx).reinterpret_as_uint(),
    0x11223344U,
    0x55667788U,
  ])
  let ctrl = SmallTuple([
    SmallInt(6), // REG_SEND
    pid_a,
    Atom("secret_cookie_v3"),
    Atom("gen_server_router"),
  ])
  let (bin_payload, s1) = gen_bytes(st, 32 + (idx % 24))
  st = s1
  let (bit_bytes, s2) = gen_bytes(st, 5)
  st = s2
  let (r1, s3) = splitmix64(st)
  let (r2, s4) = splitmix64(s3)
  st = s4
  let big_balance = (@bigint.BigInt::from_int64(r1.reinterpret_as_int64()) << 64) +
    @bigint.BigInt::from_int64(r2.reinterpret_as_int64())
  let signed_big = if (idx % 2) == 0 { big_balance } else { -big_balance }
  let tags = List(
    [Atom("telemetry"), Atom("ets_sync"), Atom("gen_server"), SmallInt(idx % 255)],
    Atom("improper_tail"),
  )
  let props = Map([
    (Atom("status"), Atom("ok")),
    (Atom("shard"), SmallInt(idx % 16)),
    (Atom("latency_us"), Int32(1200 + idx * 17)),
    (Atom("score"), Float64(0.984375 + idx.to_double() * 0.015625)),
    (Atom("balance"), BigInt(signed_big)),
    (Atom("bit_flags"), BitBinary(bit_bytes, 5)),
    (Atom("payload"), Binary(bin_payload)),
    (Atom("ascii_tag"), StringList(b"otp-27.1-node")),
    (Atom("callback"), Export("gen_server", "handle_call", 3)),
    (Atom("reply_to"), pid_b),
    (Atom("monitor_ref"), mref),
    (Atom("tags"), tags),
    (Atom("empty"), Nil),
  ])
  let payload = SmallTuple([
    Atom("$gen_call"),
    SmallTuple([pid_a, mref]),
    props,
  ])
  (ctrl, payload, st)
}

///|
pub fn benchmark() -> UInt64 {
  let tx_cache = AtomCache::new()
  let rx_cache = AtomCache::new()
  let mut acc = 14695981039346656037UL
  let mut rng = 0x9E3779B97F4A7C15UL
  let mut first_dist_len = 0
  let mut warm_dist_len = 0

  // 1. Stream 50 distributed ETF messages with persistent AtomCache
  for i = 0; i < 50; i = i + 1 {
    let (ctrl, payload, next_rng) = build_otp_message(i, rng)
    rng = next_rng
    let dist_wire = encode_dist_etf(tx_cache, ctrl, Some(payload))
    if i == 0 {
      first_dist_len = dist_wire.length()
    } else if i == 10 {
      warm_dist_len = dist_wire.length()
    }
    try {
      let (dec_ctrl, dec_payload_opt) = decode_dist_etf(rx_cache, dist_wire)
      if !term_eq(ctrl, dec_ctrl) {
        return 0xDEAD0000UL | i.to_uint64()
      }
      match dec_payload_opt {
        Some(dec_payload) =>
          if !term_eq(payload, dec_payload) {
            return 0xDEAD1000UL | i.to_uint64()
          }
        None => return 0xDEAD2000UL | i.to_uint64()
      }
      // Also test standalone (non-cached) ETF round-trip every 5th message
      if i % 5 == 0 {
        let plain_ctrl_wire = encode_etf(ctrl)
        let plain_wire = encode_etf(payload)
        if i > 0 && plain_ctrl_wire.length() + plain_wire.length() <= dist_wire.length() {
          return 0xDEAD3000UL | i.to_uint64()
        }
        let plain_dec = decode_etf(plain_wire)
        if !term_eq(payload, plain_dec) {
          return 0xDEAD4000UL | i.to_uint64()
        }
        acc = fnv_bytes(acc, plain_wire)
      }
      acc = fnv_bytes(acc, dist_wire)
      acc = term_hash(term_hash(acc, dec_ctrl), payload)
    } catch {
      _ => return 0xDEAD5000UL | i.to_uint64()
    }
  }

  // Verify warm atom-cache packet is strictly smaller than cold packet
  if warm_dist_len >= first_dist_len {
    return 0xDEAD6001UL
  }
  if tx_cache.hits == 0 || tx_cache.misses == 0 {
    return 0xDEAD6002UL
  }
  acc = fnv_u64(acc, tx_cache.hits.to_uint64())
  acc = fnv_u64(acc, tx_cache.misses.to_uint64())

  // 2. LargeTuple (>255 elements -> LARGE_TUPLE_EXT 105) + LargeBig (>255 bytes -> 111)
  let big_elems : Array[ErlTerm] = []
  for j = 0; j < 280; j = j + 1 {
    big_elems.push(if j % 2 == 0 { SmallInt(j & 0xFF) } else { Atom("elem") })
  }
  let huge_num = @bigint.BigInt::from_int(1) << 2100 // > 262 bytes -> LARGE_BIG_EXT
  let large_term = LargeTuple([BigInt(huge_num), LargeTuple(big_elems)])
  let large_wire = encode_etf(large_term)
  try {
    let large_dec = decode_etf(large_wire)
    if !term_eq(large_term, large_dec) {
      return 0xDEAD7001UL
    }
    acc = fnv_bytes(acc, large_wire)
    acc = term_hash(acc, large_dec)
  } catch {
    _ => return 0xDEAD7002UL
  }

  // 3. Negative checks
  let mut errs = 0
  try {
    let _ = decode_etf(b"\x80\x6a")
  } catch {
    InvalidMagic(128) => errs += 1
    _ => ()
  }
  try {
    let _ = decode_etf(b"\x83\x4d\x00\x00\x00\x02\x09\xaa\xbb") // invalid bit_binary tail 9
  } catch {
    InvalidBitBinaryTail(9) => errs += 1
    _ => ()
  }
  try {
    let _ = decode_etf(b"\x83\x6c\x00\x00\x00\x05\x6a") // truncated list
  } catch {
    TruncatedTerm => errs += 1
    _ => ()
  }
  if errs != 3 {
    return 0xDEAD8000UL | errs.to_uint64()
  }
  fnv_u64(acc, errs.to_uint64())
}
