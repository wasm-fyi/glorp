///|
/// Synthesizes valid and adversarial RFC 5280 / RFC 8410 Ed25519 X.509 v3 DER chains.
fn oid_ed25519() -> Array[Byte] {
  // 1.3.101.112 -> 0x2b, 0x65, 0x70
  der_wrap(0x06, [b'\x2b', b'\x65', b'\x70'])
}

///|
fn oid_bytes(b : Array[Byte]) -> Array[Byte] {
  der_wrap(0x06, b)
}

///|
fn make_name(country : String, org : String, cn : String) -> Array[Byte] {
  let rdn_c = der_set([der_seq([oid_bytes([b'\x55', b'\x04', b'\x06']), der_str(0x13, country)])])
  let rdn_o = der_set([der_seq([oid_bytes([b'\x55', b'\x04', b'\x0a']), der_str(0x0c, org)])])
  let rdn_cn = der_set([der_seq([oid_bytes([b'\x55', b'\x04', b'\x03']), der_str(0x0c, cn)])])
  der_seq([rdn_c, rdn_o, rdn_cn])
}

///|
fn make_ext(oid_b : Array[Byte], critical : Bool, inner : Array[Byte]) -> Array[Byte] {
  let parts : Array[Array[Byte]] = [oid_bytes(oid_b)]
  if critical {
    parts.push(der_bool(true))
  }
  parts.push(der_wrap(0x04, inner))
  der_seq(parts)
}

///|
fn build_cert_der(
  serial : Int,
  issuer_dn : Array[Byte],
  subject_dn : Array[Byte],
  not_before : String,
  not_after : String,
  subject_seed : Array[Byte],
  issuer_seed : Array[Byte],
  is_ca : Bool,
  path_len : Int?,
  key_cert_sign : Bool,
  san_dns : String?,
  tamper_sig : Bool,
) -> Array[Byte] {
  let subj_pk = ed25519_pubkey(subject_seed)
  let alg_id = der_seq([oid_ed25519()])
  let version_ext = der_wrap(0xa0, der_int_small(2))
  let serial_der = der_int_small(serial)
  let validity = der_seq([der_str(0x17, not_before), der_str(0x17, not_after)])
  let spki = der_seq([alg_id, der_bit_string(subj_pk, 0)])

  let exts : Array[Array[Byte]] = []
  let bc_parts : Array[Array[Byte]] = [der_bool(is_ca)]
  match path_len {
    Some(pl) => bc_parts.push(der_int_small(pl))
    None => ()
  }
  exts.push(make_ext([b'\x55', b'\x1d', b'\x13'], true, der_seq(bc_parts)))

  let ku_byte = if key_cert_sign { 0x86 } else { 0xa0 }
  exts.push(make_ext([b'\x55', b'\x1d', b'\x0f'], true, der_bit_string([ku_byte.to_byte()], 1)))

  match san_dns {
    Some(dns) => exts.push(make_ext([b'\x55', b'\x1d', b'\x11'], false, der_seq([der_str(0x82, dns)])))
    None => ()
  }

  let ext_field = der_wrap(0xa3, der_seq(exts))
  let tbs = der_seq([version_ext, serial_der, alg_id, issuer_dn, validity, subject_dn, spki, ext_field])
  let sig = ed25519_sign(issuer_seed, tbs)
  if tamper_sig {
    sig[10] = (sig[10].to_int() ^ 0x80).to_byte()
  }
  der_seq([tbs, alg_id, der_bit_string(sig, 0)])
}

///|
fn make_seed(tag : Int) -> Array[Byte] {
  let out = Array::make(32, b'\x00')
  for i = 0; i < 32; i = i + 1 {
    out[i] = ((tag * 41 + i * 17 + 0x23) & 0xff).to_byte()
  }
  out
}

///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn benchmark() -> UInt64 {
  let mut acc = 0xcbf29ce484222325UL
  // Timestamp: 2026-06-15T12:00:00Z = 1781524800
  let now_ts = 1781524800L

  for round = 0; round < 3; round = round + 1 {
    let root_seed = make_seed(round * 10 + 1)
    let int_seed = make_seed(round * 10 + 2)
    let leaf_seed = make_seed(round * 10 + 3)

    let root_dn = make_name("US", "Glorp Trust", "Glorp Root CA R" + round.to_string())
    let int_dn = make_name("US", "Glorp Trust", "Glorp Intermediate CA R" + round.to_string())
    let leaf_dn = make_name("US", "Wasmfyi", "api.glorp.wasm")

    let root_der = build_cert_der(
      1, root_dn, root_dn, "240101000000Z", "350101000000Z",
      root_seed, root_seed, true, Some(1), true, None, false,
    )
    let int_der = build_cert_der(
      2, root_dn, int_dn, "250101000000Z", "300101000000Z",
      int_seed, root_seed, true, Some(0), true, None, false,
    )
    let leaf_der = build_cert_der(
      3, int_dn, leaf_dn, "260101000000Z", "271231235959Z",
      leaf_seed, int_seed, false, None, false, Some("api.glorp.wasm"), false,
    )

    // 1. Valid 3-cert chain
    let parsed_chain = try {
      verify_x509_chain([root_der, int_der, leaf_der], now_ts)
    } catch {
      _ => return 0xDEAD0001UL
    }
    for c = 0; c < parsed_chain.length(); c = c + 1 {
      let cert = parsed_chain[c]
      acc = mix64(acc, cert.tbs.extensions.length().to_uint64())
      acc = mix64(acc, cert.tbs.validity.not_before.reinterpret_as_uint64())
      acc = mix64(acc, cert.tbs.validity.not_after.reinterpret_as_uint64())
      for k = 0; k < cert.tbs.spki_pubkey.length(); k = k + 1 {
        acc = mix64(acc, cert.tbs.spki_pubkey[k].to_uint64())
      }
      for s = 0; s < cert.tbs.san_names.length(); s = s + 1 {
        acc = mix64(acc, cert.tbs.san_names[s].length().to_uint64())
      }
    }

    // 2. Adversarial: expired leaf at now_ts = 2028-01-01
    let exp_ok = try {
      ignore(verify_x509_chain([root_der, int_der, leaf_der], 1830297600L))
      1
    } catch {
      TimeInvalid(idx) => 10 + idx
      _ => 99
    }
    if exp_ok != 12 { return 0xDEAD0002UL }
    acc = mix64(acc, exp_ok.to_uint64())

    // 3. Adversarial: intermediate with cA=false
    let non_ca_int = build_cert_der(
      4, root_dn, int_dn, "250101000000Z", "300101000000Z",
      int_seed, root_seed, false, None, true, None, false,
    )
    let non_ca_code = try {
      ignore(verify_x509_chain([root_der, non_ca_int, leaf_der], now_ts))
      0
    } catch {
      NotCa(idx) => 20 + idx
      _ => 99
    }
    if non_ca_code != 21 { return 0xDEAD0003UL }
    acc = mix64(acc, non_ca_code.to_uint64())

    // 4. Adversarial: tampered Ed25519 signature on leaf
    let bad_sig_leaf = build_cert_der(
      5, int_dn, leaf_dn, "260101000000Z", "271231235959Z",
      leaf_seed, int_seed, false, None, false, Some("api.glorp.wasm"), true,
    )
    let sig_code = try {
      ignore(verify_x509_chain([root_der, int_der, bad_sig_leaf], now_ts))
      0
    } catch {
      SignatureInvalid(idx) => 30 + idx
      _ => 99
    }
    if sig_code != 32 { return 0xDEAD0004UL }
    acc = mix64(acc, sig_code.to_uint64())

    // 5. Adversarial: root pathLen=0 violated by intermediate CA
    let tight_root = build_cert_der(
      6, root_dn, root_dn, "240101000000Z", "350101000000Z",
      root_seed, root_seed, true, Some(0), true, None, false,
    )
    let int_signed_by_tight = build_cert_der(
      7, root_dn, int_dn, "250101000000Z", "300101000000Z",
      int_seed, root_seed, true, Some(0), true, None, false,
    )
    let plen_code = try {
      ignore(verify_x509_chain([tight_root, int_signed_by_tight, leaf_der], now_ts))
      0
    } catch {
      PathLenExceeded(idx) => 40 + idx
      _ => 99
    }
    if plen_code != 40 { return 0xDEAD0005UL }
    acc = mix64(acc, plen_code.to_uint64())
  }

  acc
}
