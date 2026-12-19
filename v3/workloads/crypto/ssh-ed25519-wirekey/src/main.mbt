///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hex_to_bytes(hex : String) -> Array[Byte] {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    let hv = if hi >= '0'.to_int() && hi <= '9'.to_int() {
      hi - '0'.to_int()
    } else {
      hi - 'a'.to_int() + 10
    }
    let lv = if lo >= '0'.to_int() && lo <= '9'.to_int() {
      lo - '0'.to_int()
    } else {
      lo - 'a'.to_int() + 10
    }
    out.push(((hv << 4) | lv).to_byte())
    i += 2
  }
  out
}

///|
fn verify_rfc8032_tv1() -> Bool {
  let sk = hex_to_bytes("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
  let pk_exp = hex_to_bytes("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
  let sig_exp = hex_to_bytes(
    "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
  )
  let pk = ed25519_pubkey(sk)
  let sig = ed25519_sign(sk, [])
  for i = 0; i < 32; i = i + 1 {
    if pk[i] != pk_exp[i] {
      return false
    }
  }
  for i = 0; i < 64; i = i + 1 {
    if sig[i] != sig_exp[i] {
      return false
    }
  }
  ed25519_verify(pk, sig, [])
}

///|
pub fn benchmark() -> UInt64 {
  if !verify_rfc8032_tv1() {
    return 0xDEAD0001UL
  }
  let mut acc = 0xcbf29ce484222325UL

  let namespaces = ["file", "git", "glorp-release"]
  let hash_algs = ["sha512", "sha256", "sha512"]

  for round = 0; round < 3; round = round + 1 {
    let seed = Array::make(32, b'\x00')
    for i = 0; i < 32; i = i + 1 {
      seed[i] = ((round * 37 + i * 19 + 0x5a) & 0xff).to_byte()
    }
    let msg : Array[Byte] = []
    for i = 0; i < 64 + round * 13; i = i + 1 {
      msg.push(((i * 23 + round * 11) & 0xff).to_byte())
    }
    let ns = namespaces[round]
    let halg = hash_algs[round]

    let armored = try {
      encode_sshsig_armored(seed, ns, halg, msg)
    } catch {
      _ => return 0xDEAD0002UL
    }

    // Valid verification
    let (ok, parsed_opt) = verify_sshsig_armored(armored, ns, msg)
    if !ok {
      return 0xDEAD0003UL
    }
    match parsed_opt {
      Some(blob) => {
        acc = mix64(acc, blob.version.to_uint64())
        for i = 0; i < 32; i = i + 1 {
          acc = mix64(acc, blob.pubkey.pubkey[i].to_uint64())
        }
        for i = 0; i < 64; i = i + 1 {
          acc = mix64(acc, blob.signature.sig_bytes[i].to_uint64())
        }
      }
      None => return 0xDEAD0004UL
    }

    // Negative 1: wrong namespace
    let (wrong_ns_ok, _) = verify_sshsig_armored(armored, "ssh-other", msg)
    if wrong_ns_ok {
      return 0xDEAD0005UL
    }
    acc = mix64(acc, 0x1111UL)

    // Negative 2: tampered message
    let bad_msg = msg.copy()
    bad_msg[0] = (bad_msg[0].to_int() ^ 0x01).to_byte()
    let (bad_msg_ok, _) = verify_sshsig_armored(armored, ns, bad_msg)
    if bad_msg_ok {
      return 0xDEAD0006UL
    }
    acc = mix64(acc, 0x2222UL)

    // Negative 3: malformed armor
    let (bad_armor_ok, _) = verify_sshsig_armored("-----BEGIN SSH SIGNATURE-----\n@@@\n-----END SSH SIGNATURE-----", ns, msg)
    if bad_armor_ok {
      return 0xDEAD0007UL
    }
    acc = mix64(acc, 0x3333UL)
  }

  acc
}
