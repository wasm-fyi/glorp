fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x = x ^ (x >> 31)
  x
}

fn fold_bytes(h_in : UInt64, b : Bytes) -> UInt64 {
  let mut h = h_in
  for i = 0; i < b.length(); i = i + 1 {
    h = mix64(h, b[i].to_uint64())
  }
  h
}

fn make_protected_header(alg : Int, kid : Bytes) -> Bytes {
  // CBOR map { 1 (alg): alg, 4 (kid): kid }
  let alg_val = if alg >= 0 { CUint(alg.to_uint64()) } else { CNint((-1 - alg).to_uint64()) }
  let hdr = CMap([
    (CUint(1UL), alg_val),
    (CUint(4UL), CBytes(kid)),
  ])
  cbor_encode(hdr)
}

fn make_sign1_envelope(prot : Bytes, payload : Bytes, sig : Bytes) -> Bytes {
  let unprot = CMap([(CUint(5UL), CBytes(b"\x01\x02\x03\x04"))])
  cbor_encode(CTag(18UL, CArray([CBytes(prot), unprot, CBytes(payload), CBytes(sig)])))
}

pub fn benchmark() -> UInt64 {
  let pp = p256_params()
  let ep = ed_params()

  // Derive deterministic ES256 keypair
  let p256_sk = mod_pos(
    bigint_from_be(sha256(b"glorp-cose-es256-attestation-key-v3")),
    pp.n - @bigint.BigInt::from_int(1),
  ) + @bigint.BigInt::from_int(1)
  let g_jac : P256Jac = { x: pp.gx, y: pp.gy, z: @bigint.BigInt::from_int(1) }
  let pk_jac = p256_mul(pp, g_jac, p256_sk)
  let zinv = mod_inv(pk_jac.z, pp.p)
  let zinv2 = mod_pos(zinv * zinv, pp.p)
  let zinv3 = mod_pos(zinv2 * zinv, pp.p)
  let p256_pk_x = mod_pos(pk_jac.x * zinv2, pp.p)
  let p256_pk_y = mod_pos(pk_jac.y * zinv3, pp.p)
  let es256_key : CoseKey = { alg: -7, p256_x: p256_pk_x, p256_y: p256_pk_y, ed_pk: b"" }

  // Derive deterministic Ed25519 keypair
  let ed_seed = sha256(b"glorp-cose-eddsa-attestation-key-v3")
  let (ed_pk_bytes, _, _) = ed25519_derive_pk(ep, ed_seed)
  let eddsa_key : CoseKey = {
    alg: -8,
    p256_x: @bigint.BigInt::from_int(0),
    p256_y: @bigint.BigInt::from_int(0),
    ed_pk: ed_pk_bytes,
  }

  let mut acc = 14695981039346656037UL
  let external_aad = b"webauthn-fido2-attestation-v3"

  // 1. Verify valid ES256 and EdDSA COSE_Sign1 envelopes
  for round = 0; round < 3; round = round + 1 {
    let payload_buf = Buffer()
    payload_buf.write_bytesview(b"rpIdHash:glorp.wasm.fyi|flags:0x45|signCount:")
    let sc = round.reinterpret_as_uint() + 100U
    payload_buf.write_byte(((sc >> 24) & 0xFFU).to_byte())
    payload_buf.write_byte(((sc >> 16) & 0xFFU).to_byte())
    payload_buf.write_byte(((sc >> 8) & 0xFFU).to_byte())
    payload_buf.write_byte((sc & 0xFFU).to_byte())
    let payload = payload_buf.to_bytes()

    // ES256 envelope
    let prot_es = make_protected_header(-7, b"es256-hw-key-01")
    let sig_struct_es = build_sig_structure(prot_es, external_aad, payload)
    let sig_es = p256_sign_det(pp, p256_sk, sig_struct_es)
    let env_es = make_sign1_envelope(prot_es, payload, sig_es)

    let ver_es = try {
      let (alg, kid, ss) = cose_verify_sign1(pp, ep, env_es, external_aad, es256_key)
      acc = mix64(acc, alg.to_int64().reinterpret_as_uint64())
      acc = fold_bytes(acc, kid)
      acc = fold_bytes(acc, ss)
      true
    } catch {
      _ => false
    }
    if !ver_es { return 0xDEAD0001UL | round.to_uint64() }

    // EdDSA envelope
    let prot_ed = make_protected_header(-8, b"eddsa-hw-key-02")
    let sig_struct_ed = build_sig_structure(prot_ed, external_aad, payload)
    let sig_ed = ed25519_sign(ep, ed_seed, sig_struct_ed)
    let env_ed = make_sign1_envelope(prot_ed, payload, sig_ed)

    let ver_ed = try {
      let (alg, kid, ss) = cose_verify_sign1(pp, ep, env_ed, external_aad, eddsa_key)
      acc = mix64(acc, alg.to_int64().reinterpret_as_uint64())
      acc = fold_bytes(acc, kid)
      acc = fold_bytes(acc, ss)
      true
    } catch {
      _ => false
    }
    if !ver_ed { return 0xDEAD0002UL | round.to_uint64() }
  }

  // 2. Negative exception recovery checks (tampered signature, wrong tag, truncated CBOR)
  let prot_t = make_protected_header(-7, b"es256-hw-key-01")
  let pay_t = b"tamper-check-payload"
  let sig_t = p256_sign_det(pp, p256_sk, build_sig_structure(prot_t, external_aad, pay_t))
  let mut env_bad = make_sign1_envelope(prot_t, pay_t, sig_t)
  // Tamper last byte of signature
  let bad_arr = FixedArray::makei(env_bad.length(), fn(i) { env_bad[i] })
  bad_arr[bad_arr.length() - 1] = (bad_arr[bad_arr.length() - 1].to_int() ^ 0x01).to_byte()
  env_bad = Bytes::from_array(bad_arr)

  let err1 = try {
    let _ = cose_verify_sign1(pp, ep, env_bad, external_aad, es256_key)
    0
  } catch {
    InvalidSignature => 101
    _ => 999
  }
  if err1 != 101 { return 0xDEAD0010UL }
  acc = mix64(acc, err1.to_uint64())

  // Truncated CBOR -> CborSyntax(UnexpectedEof)
  let trunc = env_bad[0:5].to_owned()
  let err2 = try {
    let _ = cose_verify_sign1(pp, ep, trunc, external_aad, es256_key)
    0
  } catch {
    CborSyntax(UnexpectedEof) => 202
    _ => 999
  }
  if err2 != 202 { return 0xDEAD0020UL }
  acc = mix64(acc, err2.to_uint64())

  // Wrong COSE tag (tag 99 instead of 18) -> BadEnvelopeTag
  let wrong_tag = cbor_encode(CTag(99UL, CArray([CBytes(prot_t), CMap([]), CBytes(pay_t), CBytes(sig_t)])))
  let err3 = try {
    let _ = cose_verify_sign1(pp, ep, wrong_tag, external_aad, es256_key)
    0
  } catch {
    BadEnvelopeTag => 303
    _ => 999
  }
  if err3 != 303 { return 0xDEAD0030UL }
  acc = mix64(acc, err3.to_uint64())

  acc
}
