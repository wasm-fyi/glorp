///|
/// WasmGC X.509 v3 Certificate Object Graph & RFC 5280 / RFC 8410 Chain Validator.
pub suberror X509Error {
  MalformedCert(String)
  UnsupportedAlg(String)
  SignatureInvalid(Int)
  TimeInvalid(Int)
  NotCa(Int)
  PathLenExceeded(Int)
  KeyUsageViolation(Int)
  IssuerMismatch(Int)
  UnhandledCriticalExt(String)
}

///|
pub struct RdnAttr {
  oid : String
  value : String
}

///|
pub struct X509Name {
  attrs : Array[RdnAttr]
  canonical : String
}

///|
pub struct Validity {
  not_before : Int64
  not_after : Int64
}

///|
pub struct BasicConstraints {
  is_ca : Bool
  path_len : Int?
}

///|
pub struct KeyUsage {
  digital_signature : Bool
  key_encipherment : Bool
  key_cert_sign : Bool
  crl_sign : Bool
}

///|
pub struct X509Extension {
  oid : String
  critical : Bool
  value : Array[Byte]
}

///|
pub struct TbsCertificate {
  version : Int
  serial : Array[Byte]
  sig_alg_oid : String
  issuer : X509Name
  validity : Validity
  subject : X509Name
  spki_alg_oid : String
  spki_pubkey : Array[Byte]
  basic_constraints : BasicConstraints?
  key_usage : KeyUsage?
  san_names : Array[String]
  extensions : Array[X509Extension]
  tbs_raw : Array[Byte]
}

///|
pub struct X509Cert {
  tbs : TbsCertificate
  sig_alg_oid : String
  sig_bytes : Array[Byte]
}

///|
fn parse_name(data : Array[Byte], node : DerNode) -> X509Name raise {
  if node.tag != 0x30 {
    raise MalformedCert("Name must be SEQUENCE")
  }
  let attrs : Array[RdnAttr] = []
  let sb = StringBuilder()
  for i = 0; i < node.children.length(); i = i + 1 {
    let rdn = node.children[i]
    if rdn.tag != 0x31 {
      raise MalformedCert("RDN must be SET")
    }
    for j = 0; j < rdn.children.length(); j = j + 1 {
      let atv = rdn.children[j]
      if atv.tag != 0x30 || atv.children.length() < 2 {
        raise MalformedCert("AttributeTypeAndValue invalid")
      }
      let oid = decode_oid(data, atv.children[0])
      let val = decode_ascii_str(data, atv.children[1])
      attrs.push({ oid, value: val })
      if sb.to_string().length() > 0 {
        sb.write_char(',')
      }
      sb.write_string(oid)
      sb.write_char('=')
      sb.write_string(val)
    }
  }
  { attrs, canonical: sb.to_string() }
}

///|
fn parse_basic_constraints(raw : Array[Byte]) -> BasicConstraints raise {
  let seq = parse_der_root(raw)
  if seq.tag != 0x30 {
    raise MalformedCert("BasicConstraints not SEQUENCE")
  }
  let mut is_ca = false
  let mut path_len : Int? = None
  let mut idx = 0
  if idx < seq.children.length() && seq.children[idx].tag == 0x01 {
    let bn = seq.children[idx]
    if bn.val_end - bn.val_start != 1 {
      raise MalformedCert("Invalid BOOLEAN in BasicConstraints")
    }
    is_ca = raw[bn.val_start].to_int() != 0
    idx += 1
  }
  if idx < seq.children.length() && seq.children[idx].tag == 0x02 {
    let pn = seq.children[idx]
    let mut v = 0
    for k = pn.val_start; k < pn.val_end; k = k + 1 {
      v = (v << 8) | raw[k].to_int()
    }
    path_len = Some(v)
  }
  { is_ca, path_len }
}

///|
fn parse_key_usage(raw : Array[Byte]) -> KeyUsage raise {
  let bs = parse_der_root(raw)
  if bs.tag != 0x03 || bs.val_end - bs.val_start < 2 {
    raise MalformedCert("KeyUsage not BIT STRING")
  }
  let b0 = raw[bs.val_start + 1].to_int()
  {
    digital_signature: (b0 & 0x80) != 0,
    key_encipherment: (b0 & 0x20) != 0,
    key_cert_sign: (b0 & 0x04) != 0,
    crl_sign: (b0 & 0x02) != 0,
  }
}

///|
fn parse_san(raw : Array[Byte]) -> Array[String] raise {
  let seq = parse_der_root(raw)
  if seq.tag != 0x30 {
    raise MalformedCert("SAN not SEQUENCE")
  }
  let out : Array[String] = []
  for i = 0; i < seq.children.length(); i = i + 1 {
    let gn = seq.children[i]
    if gn.tag == 0x82 {
      out.push(decode_ascii_str(raw, gn))
    }
  }
  out
}

///|
pub fn parse_x509_der(der : Array[Byte]) -> X509Cert raise {
  let root = parse_der_root(der)
  if root.tag != 0x30 || root.children.length() != 3 {
    raise MalformedCert("Certificate must have 3 fields")
  }
  let tbs_node = root.children[0]
  let alg_node = root.children[1]
  let sig_node = root.children[2]
  if tbs_node.tag != 0x30 || tbs_node.children.length() < 6 {
    raise MalformedCert("TBSCertificate invalid")
  }
  let tbs_raw = slice_bytes(der, tbs_node.tlv_start, tbs_node.tlv_end)

  let mut idx = 0
  let mut version = 0
  if tbs_node.children[0].tag == 0xa0 {
    let vwrap = tbs_node.children[0]
    if vwrap.children.length() != 1 || vwrap.children[0].tag != 0x02 {
      raise MalformedCert("Version invalid")
    }
    let vn = vwrap.children[0]
    version = der[vn.val_start].to_int()
    idx += 1
  }
  if version != 2 {
    raise MalformedCert("Only X.509 v3 supported")
  }

  let serial_node = tbs_node.children[idx]; idx += 1
  let serial = slice_bytes(der, serial_node.val_start, serial_node.val_end)

  let tbs_alg_node = tbs_node.children[idx]; idx += 1
  if tbs_alg_node.tag != 0x30 || tbs_alg_node.children.length() < 1 {
    raise MalformedCert("TBS signature algorithm invalid")
  }
  let tbs_sig_oid = decode_oid(der, tbs_alg_node.children[0])

  let issuer = parse_name(der, tbs_node.children[idx]); idx += 1

  let val_node = tbs_node.children[idx]; idx += 1
  if val_node.tag != 0x30 || val_node.children.length() != 2 {
    raise MalformedCert("Validity invalid")
  }
  let not_before = decode_asn1_time(der, val_node.children[0])
  let not_after = decode_asn1_time(der, val_node.children[1])
  let validity : Validity = { not_before, not_after }

  let subject = parse_name(der, tbs_node.children[idx]); idx += 1

  let spki_node = tbs_node.children[idx]; idx += 1
  if spki_node.tag != 0x30 || spki_node.children.length() != 2 {
    raise MalformedCert("SPKI invalid")
  }
  let spki_alg = spki_node.children[0]
  if spki_alg.tag != 0x30 || spki_alg.children.length() < 1 {
    raise MalformedCert("SPKI algorithm invalid")
  }
  let spki_alg_oid = decode_oid(der, spki_alg.children[0])
  let spki_bs = spki_node.children[1]
  if spki_bs.tag != 0x03 || spki_bs.val_end - spki_bs.val_start < 1 {
    raise MalformedCert("SPKI key not BIT STRING")
  }
  let spki_pubkey = slice_bytes(der, spki_bs.val_start + 1, spki_bs.val_end)

  let mut basic_constraints : BasicConstraints? = None
  let mut key_usage : KeyUsage? = None
  let mut san_names : Array[String] = []
  let extensions : Array[X509Extension] = []

  while idx < tbs_node.children.length() {
    let ch = tbs_node.children[idx]
    idx += 1
    if ch.tag == 0xa3 && ch.children.length() == 1 {
      let ext_seq = ch.children[0]
      for e = 0; e < ext_seq.children.length(); e = e + 1 {
        let ex = ext_seq.children[e]
        if ex.tag != 0x30 || ex.children.length() < 2 {
          raise MalformedCert("Extension invalid")
        }
        let oid = decode_oid(der, ex.children[0])
        let mut critical = false
        let mut val_idx = 1
        if ex.children[val_idx].tag == 0x01 {
          critical = der[ex.children[val_idx].val_start].to_int() != 0
          val_idx += 1
        }
        let oct = ex.children[val_idx]
        if oct.tag != 0x04 {
          raise MalformedCert("ExtnValue must be OCTET STRING")
        }
        let ext_bytes = slice_bytes(der, oct.val_start, oct.val_end)
        extensions.push({ oid, critical, value: ext_bytes })
        if oid == "2.5.29.19" {
          basic_constraints = Some(parse_basic_constraints(ext_bytes))
        } else if oid == "2.5.29.15" {
          key_usage = Some(parse_key_usage(ext_bytes))
        } else if oid == "2.5.29.17" {
          san_names = parse_san(ext_bytes)
        } else if critical {
          raise UnhandledCriticalExt(oid)
        }
      }
    }
  }

  if alg_node.tag != 0x30 || alg_node.children.length() < 1 {
    raise MalformedCert("Outer sigAlg invalid")
  }
  let outer_sig_oid = decode_oid(der, alg_node.children[0])
  if outer_sig_oid != tbs_sig_oid || outer_sig_oid != "1.3.101.112" {
    raise UnsupportedAlg(outer_sig_oid)
  }
  if spki_alg_oid != "1.3.101.112" {
    raise UnsupportedAlg(spki_alg_oid)
  }
  if sig_node.tag != 0x03 || sig_node.val_end - sig_node.val_start != 65 {
    raise MalformedCert("Ed25519 signature must be 64 bytes")
  }
  let sig_bytes = slice_bytes(der, sig_node.val_start + 1, sig_node.val_end)

  {
    tbs: {
      version,
      serial,
      sig_alg_oid: tbs_sig_oid,
      issuer,
      validity,
      subject,
      spki_alg_oid,
      spki_pubkey,
      basic_constraints,
      key_usage,
      san_names,
      extensions,
      tbs_raw,
    },
    sig_alg_oid: outer_sig_oid,
    sig_bytes,
  }
}

///|
/// Verifies a full X.509 chain ordered [RootCA, IntermediateCA..., Leaf].
pub fn verify_x509_chain(certs_der : Array[Array[Byte]], now_ts : Int64) -> Array[X509Cert] raise {
  if certs_der.length() == 0 {
    raise MalformedCert("Empty chain")
  }
  let certs : Array[X509Cert] = []
  for i = 0; i < certs_der.length(); i = i + 1 {
    certs.push(parse_x509_der(certs_der[i]))
  }

  for i = 0; i < certs.length(); i = i + 1 {
    let c = certs[i]
    if now_ts < c.tbs.validity.not_before || now_ts > c.tbs.validity.not_after {
      raise TimeInvalid(i)
    }
    if i == 0 {
      // Root CA must be self-issued & self-signed with CA=true
      if c.tbs.issuer.canonical != c.tbs.subject.canonical {
        raise IssuerMismatch(0)
      }
      match c.tbs.basic_constraints {
        Some(bc) => if !bc.is_ca { raise NotCa(0) }
        None => raise NotCa(0)
      }
      if !ed25519_verify(c.tbs.spki_pubkey, c.sig_bytes, c.tbs.tbs_raw) {
        raise SignatureInvalid(0)
      }
    } else {
      let issuer = certs[i - 1]
      if c.tbs.issuer.canonical != issuer.tbs.subject.canonical {
        raise IssuerMismatch(i)
      }
      let bc = match issuer.tbs.basic_constraints {
        Some(b) => b
        None => raise NotCa(i - 1)
      }
      if !bc.is_ca {
        raise NotCa(i - 1)
      }
      match bc.path_len {
        Some(max_sub) => {
          // Number of remaining intermediate CAs below `issuer` before leaf
          let sub_cas = certs.length() - 1 - i
          if sub_cas > max_sub {
            raise PathLenExceeded(i - 1)
          }
        }
        None => ()
      }
      match issuer.tbs.key_usage {
        Some(ku) => if !ku.key_cert_sign { raise KeyUsageViolation(i - 1) }
        None => ()
      }
      if !ed25519_verify(issuer.tbs.spki_pubkey, c.sig_bytes, c.tbs.tbs_raw) {
        raise SignatureInvalid(i)
      }
    }
  }
  certs
}
