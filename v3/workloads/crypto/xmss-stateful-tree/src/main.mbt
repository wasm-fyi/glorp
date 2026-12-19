///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn make_seed(tag : Int) -> FixedArray[Byte] {
  let out = FixedArray::make(32, b'\x00')
  for i = 0; i < 32; i = i + 1 {
    out[i] = ((tag * 53 + i * 29 + 0x1f) & 0xff).to_byte()
  }
  out
}

///|
pub fn benchmark() -> UInt64 {
  let ctx = Sha256Ctx::new()
  let sc = WotsScratch::new()
  let sk_seed = make_seed(1)
  let sk_prf = make_seed(2)
  let pub_seed = make_seed(3)

  let (sk, pk) = xmss_keygen_bds(ctx, sc, sk_seed, sk_prf, pub_seed)
  let mut acc = 0xcbf29ce484222325UL
  for i = 0; i < 32; i = i + 1 {
    acc = mix64(acc, pk.root[i].to_uint64())
  }

  // Sign and verify 24 sequential stateful XMSS signatures (crossing 2^0..2^4 BDS boundaries)
  for step = 0; step < 24; step = step + 1 {
    let msg : Array[Byte] = []
    for j = 0; j < 40 + (step % 17); j = j + 1 {
      msg.push(((step * 31 + j * 13 + 7) & 0xff).to_byte())
    }
    let sig = match xmss_sign(ctx, sc, sk, msg) {
      Some(s) => s
      None => return 0xDEAD0001UL
    }
    if !xmss_verify(ctx, sc, pk, msg, sig) {
      return 0xDEAD1000UL | step.to_uint64()
    }
    acc = mix64(acc, sig.idx.to_uint64())
    for k = 0; k < 32; k = k + 1 {
      acc = mix64(acc, sig.r_bytes[k].to_uint64())
    }
    for h = 0; h < xmss_h; h = h + 1 {
      acc = mix64(acc, sig.auth_path[h][0].to_uint64())
    }

    // Tamper check every 6th signature
    if step % 6 == 0 {
      let bad_msg = msg.copy()
      bad_msg[0] = (bad_msg[0].to_int() ^ 0x01).to_byte()
      if xmss_verify(ctx, sc, pk, bad_msg, sig) {
        return 0xDEAD2000UL | step.to_uint64()
      }
      acc = mix64(acc, 0x9999UL)
    }
  }

  // Verify BDS treehash stack invariants
  acc = mix64(acc, sk.idx.to_uint64())
  acc = mix64(acc, sk.bds.stack.length().to_uint64())
  acc
}
