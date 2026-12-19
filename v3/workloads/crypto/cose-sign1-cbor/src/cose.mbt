/// RFC 9052 COSE_Sign1 CBOR attestation envelope verifier & Sig_structure builder.

priv suberror CoseError {
  CborSyntax(CborError)
  BadEnvelopeTag
  MalformedSign1Array
  MalformedProtectedHeader
  UnsupportedAlg(Int)
  InvalidSignature
}

priv struct CoseKey {
  alg : Int // -7 = ES256, -8 = EdDSA
  p256_x : @bigint.BigInt
  p256_y : @bigint.BigInt
  ed_pk : Bytes
}

fn cbor_decode_cose(data : Bytes) -> CborValue raise CoseError {
  try {
    cbor_decode(data)
  } catch {
    e => raise CborSyntax(e)
  }
}

fn cbor_to_signed_int(v : CborValue) -> Int? {
  match v {
    CUint(u) => Some(u.to_int())
    CNint(u) => Some(-1 - u.to_int())
    _ => None
  }
}

fn build_sig_structure(body_protected : Bytes, external_aad : Bytes, payload : Bytes) -> Bytes {
  // RFC 9052 Section 4.4: Sig_structure = ["Signature1", body_protected, external_aad, payload]
  let ctx = CText(b"Signature1")
  let arr = CArray([ctx, CBytes(body_protected), CBytes(external_aad), CBytes(payload)])
  cbor_encode(arr)
}

fn parse_protected_alg(prot_bytes : Bytes) -> (Int, Bytes) raise CoseError {
  if prot_bytes.length() == 0 {
    raise MalformedProtectedHeader
  }
  let hdr = cbor_decode_cose(prot_bytes)
  match hdr {
    CMap(entries) => {
      let mut alg : Int? = None
      let mut kid = b""
      for i = 0; i < entries.length(); i = i + 1 {
        let (k, v) = entries[i]
        match cbor_to_signed_int(k) {
          Some(1) => alg = cbor_to_signed_int(v)
          Some(4) => {
            match v {
              CBytes(kb) => kid = kb
              _ => ()
            }
          }
          _ => ()
        }
      }
      match alg {
        Some(a) => (a, kid)
        None => raise MalformedProtectedHeader
      }
    }
    _ => raise MalformedProtectedHeader
  }
}

fn cose_verify_sign1(
  pp : P256Params,
  ep : EdParams,
  envelope_cbor : Bytes,
  external_aad : Bytes,
  key : CoseKey,
) -> (Int, Bytes, Bytes) raise CoseError {
  let root = cbor_decode_cose(envelope_cbor)
  let arr = match root {
    CTag(18UL, CArray(elems)) => elems
    CTag(_, _) => raise BadEnvelopeTag
    CArray(elems) => elems
    _ => raise MalformedSign1Array
  }
  if arr.length() != 4 {
    raise MalformedSign1Array
  }
  let prot_bytes = match arr[0] {
    CBytes(b) => b
    _ => raise MalformedSign1Array
  }
  let payload = match arr[2] {
    CBytes(b) => b
    _ => raise MalformedSign1Array
  }
  let signature = match arr[3] {
    CBytes(b) => b
    _ => raise MalformedSign1Array
  }

  let (alg, kid) = parse_protected_alg(prot_bytes)
  if alg != key.alg {
    raise UnsupportedAlg(alg)
  }

  let sig_struct = build_sig_structure(prot_bytes, external_aad, payload)
  let ok = if alg == -7 {
    p256_verify(pp, key.p256_x, key.p256_y, sig_struct, signature)
  } else if alg == -8 {
    ed25519_verify(ep, key.ed_pk, sig_struct, signature)
  } else {
    raise UnsupportedAlg(alg)
  }

  if !ok {
    raise InvalidSignature
  }
  (alg, kid, sig_struct)
}
