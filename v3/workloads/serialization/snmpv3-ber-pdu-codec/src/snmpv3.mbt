///|
/// RFC 3412 / RFC 3414 SNMPv3 USM ScopedPDU codec and WasmGC VarBind OID resolver.

pub enum SnmpValue {
  Int32Val(Int)
  Counter32(UInt)
  Gauge32(UInt)
  TimeTicks(UInt)
  Counter64(UInt64)
  OctetStr(Array[Byte])
  OidVal(Array[UInt])
  NullVal
}

pub struct VarBind {
  oid : Array[UInt]
  val : SnmpValue
}

pub struct ScopedPdu {
  context_engine_id : Array[Byte]
  context_name : Array[Byte]
  pdu_tag : Byte // 0xa0 GetRequest, 0xa2 Response, 0xa5 GetBulkRequest, 0xa7 SNMPv2-Trap
  request_id : Int
  error_status : Int
  error_index : Int
  varbinds : Array[VarBind]
}

pub struct UsmSecurityParams {
  engine_id : Array[Byte]
  engine_boots : Int
  engine_time : Int
  user_name : Array[Byte]
  auth_params : Array[Byte] // 12 bytes
  priv_params : Array[Byte] // 8 bytes
}

pub struct SnmpV3Message {
  msg_id : Int
  msg_max_size : Int
  msg_flags : Byte // bit0=auth, bit1=priv, bit2=reportable
  security_model : Int // 3 = USM
  usm : UsmSecurityParams
  scoped_pdu : ScopedPdu
}

extern "wasm" fn usm_validate_v3(
  flags : Int,
  auth_ok : Int,
  time_delta : Int,
  ber_len : Int,
) -> Int = "snmp_exn" "usm_validate_v3"

fn encode_snmp_value(v : SnmpValue) -> Array[Byte] {
  match v {
    Int32Val(x) => ber_encode_int(x)
    Counter32(x) => ber_encode_uint32(b'\x41', x)
    Gauge32(x) => ber_encode_uint32(b'\x42', x)
    TimeTicks(x) => ber_encode_uint32(b'\x43', x)
    Counter64(x) => ber_encode_uint64(b'\x46', x)
    OctetStr(bs) => ber_wrap(b'\x04', bs)
    OidVal(arcs) => ber_encode_oid(arcs)
    NullVal => ber_wrap(b'\x05', [])
  }
}

fn decode_snmp_value(tag : Byte, body : Array[Byte]) -> SnmpValue raise BerError {
  if tag == b'\x02' {
    Int32Val(ber_decode_int(body))
  } else if tag == b'\x41' {
    Counter32(ber_decode_uint64(body).to_uint())
  } else if tag == b'\x42' {
    Gauge32(ber_decode_uint64(body).to_uint())
  } else if tag == b'\x43' {
    TimeTicks(ber_decode_uint64(body).to_uint())
  } else if tag == b'\x46' {
    Counter64(ber_decode_uint64(body))
  } else if tag == b'\x04' {
    OctetStr(body)
  } else if tag == b'\x06' {
    OidVal(ber_decode_oid(body))
  } else if tag == b'\x05' {
    NullVal
  } else {
    raise UnexpectedTag(b'\x02', tag)
  }
}

pub fn encode_scoped_pdu(pdu : ScopedPdu) -> Array[Byte] {
  let vb_encoded : Array[Array[Byte]] = []
  for vb in pdu.varbinds {
    let pair = ber_concat([ber_encode_oid(vb.oid), encode_snmp_value(vb.val)])
    vb_encoded.push(ber_wrap(b'\x30', pair))
  }
  let vbl = ber_wrap(b'\x30', ber_concat(vb_encoded))
  let pdu_inner = ber_concat([
    ber_encode_int(pdu.request_id),
    ber_encode_int(pdu.error_status),
    ber_encode_int(pdu.error_index),
    vbl,
  ])
  let pdu_tlv = ber_wrap(pdu.pdu_tag, pdu_inner)
  ber_wrap(
    b'\x30',
    ber_concat([
      ber_wrap(b'\x04', pdu.context_engine_id),
      ber_wrap(b'\x04', pdu.context_name),
      pdu_tlv,
    ]),
  )
}

pub fn decode_scoped_pdu(bytes : Array[Byte]) -> ScopedPdu raise BerError {
  let outer_r = BerReader::new(bytes)
  let outer_body = outer_r.expect_tlv(b'\x30')
  let r = BerReader::new(outer_body)
  let ctx_eid = r.expect_tlv(b'\x04')
  let ctx_name = r.expect_tlv(b'\x04')
  let (pdu_tag, pdu_body) = r.read_tlv()
  let pr = BerReader::new(pdu_body)
  let request_id = ber_decode_int(pr.expect_tlv(b'\x02'))
  let error_status = ber_decode_int(pr.expect_tlv(b'\x02'))
  let error_index = ber_decode_int(pr.expect_tlv(b'\x02'))
  let vbl_body = pr.expect_tlv(b'\x30')
  let vr = BerReader::new(vbl_body)
  let varbinds : Array[VarBind] = []
  while vr.remaining() > 0 {
    let vb_body = vr.expect_tlv(b'\x30')
    let item_r = BerReader::new(vb_body)
    let oid = ber_decode_oid(item_r.expect_tlv(b'\x06'))
    let (vtag, vbody) = item_r.read_tlv()
    let val = decode_snmp_value(vtag, vbody)
    varbinds.push({ oid, val })
  }
  {
    context_engine_id: ctx_eid,
    context_name: ctx_name,
    pdu_tag,
    request_id,
    error_status,
    error_index,
    varbinds,
  }
}

fn build_aes_iv(boots : Int, time : Int, salt : Array[Byte]) -> Array[Byte] {
  let iv = Array::make(16, b'\x00')
  iv[0] = ((boots >> 24) & 0xff).to_byte()
  iv[1] = ((boots >> 16) & 0xff).to_byte()
  iv[2] = ((boots >> 8) & 0xff).to_byte()
  iv[3] = (boots & 0xff).to_byte()
  iv[4] = ((time >> 24) & 0xff).to_byte()
  iv[5] = ((time >> 16) & 0xff).to_byte()
  iv[6] = ((time >> 8) & 0xff).to_byte()
  iv[7] = (time & 0xff).to_byte()
  for i = 0; i < 8 && i < salt.length(); i = i + 1 {
    iv[8 + i] = salt[i]
  }
  iv
}

pub fn encode_snmpv3_message(
  msg : SnmpV3Message,
  auth_key : Array[Byte],
  priv_key : Array[Byte],
) -> Array[Byte] {
  let has_auth = (msg.msg_flags.to_int() & 0x01) != 0
  let has_priv = (msg.msg_flags.to_int() & 0x02) != 0

  let scoped_plain = encode_scoped_pdu(msg.scoped_pdu)
  let scoped_wire = if has_priv {
    let iv = build_aes_iv(msg.usm.engine_boots, msg.usm.engine_time, msg.usm.priv_params)
    ber_wrap(b'\x04', aes128_cfb_crypt(priv_key, iv, scoped_plain, true))
  } else {
    scoped_plain
  }

  let zero_auth = if has_auth { Array::make(12, b'\x00') } else { [] }
  let priv_param = if has_priv { msg.usm.priv_params } else { [] }
  let usm_seq = ber_wrap(
    b'\x30',
    ber_concat([
      ber_wrap(b'\x04', msg.usm.engine_id),
      ber_encode_int(msg.usm.engine_boots),
      ber_encode_int(msg.usm.engine_time),
      ber_wrap(b'\x04', msg.usm.user_name),
      ber_wrap(b'\x04', zero_auth),
      ber_wrap(b'\x04', priv_param),
    ]),
  )

  let global_hdr = ber_wrap(
    b'\x30',
    ber_concat([
      ber_encode_int(msg.msg_id),
      ber_encode_int(msg.msg_max_size),
      ber_wrap(b'\x04', [msg.msg_flags]),
      ber_encode_int(msg.security_model),
    ]),
  )

  let pkt = ber_wrap(
    b'\x30',
    ber_concat([
      ber_encode_int(3),
      global_hdr,
      ber_wrap(b'\x04', usm_seq),
      scoped_wire,
    ]),
  )

  if has_auth {
    let mac = hmac_sha256(auth_key, pkt)
    // Locate the 12-byte zeroed msgAuthenticationParameters field inside pkt
    // (preceded by 0x04 0x0c and 12 zero bytes)
    let mut patched = false
    for i = 0; i + 14 <= pkt.length(); i = i + 1 {
      if !patched && pkt[i] == b'\x04' && pkt[i + 1] == b'\x0c' {
        let mut all_zero = true
        for j = 0; j < 12; j = j + 1 {
          if pkt[i + 2 + j] != b'\x00' {
            all_zero = false
          }
        }
        if all_zero {
          for j = 0; j < 12; j = j + 1 {
            pkt[i + 2 + j] = mac[j]
          }
          patched = true
        }
      }
    }
  }
  pkt
}

pub fn decode_and_verify_snmpv3(
  pkt : Array[Byte],
  auth_key : Array[Byte],
  priv_key : Array[Byte],
  local_engine_time : Int,
) -> (Int, SnmpV3Message?) {
  try {
    let top_r = BerReader::new(pkt)
    let top_body = top_r.expect_tlv(b'\x30')
    let mr = BerReader::new(top_body)
    let ver = ber_decode_int(mr.expect_tlv(b'\x02'))
    if ver != 3 {
      return (-10, None)
    }

    let gh_body = mr.expect_tlv(b'\x30')
    let ghr = BerReader::new(gh_body)
    let msg_id = ber_decode_int(ghr.expect_tlv(b'\x02'))
    let msg_max_size = ber_decode_int(ghr.expect_tlv(b'\x02'))
    let flags_bs = ghr.expect_tlv(b'\x04')
    if flags_bs.length() != 1 {
      return (-11, None)
    }
    let msg_flags = flags_bs[0]
    let security_model = ber_decode_int(ghr.expect_tlv(b'\x02'))

    let usm_bytes = mr.expect_tlv(b'\x04')
    let ur0 = BerReader::new(usm_bytes)
    let usm_body = ur0.expect_tlv(b'\x30')
    let ur = BerReader::new(usm_body)
    let engine_id = ur.expect_tlv(b'\x04')
    let engine_boots = ber_decode_int(ur.expect_tlv(b'\x02'))
    let engine_time = ber_decode_int(ur.expect_tlv(b'\x02'))
    let user_name = ur.expect_tlv(b'\x04')
    let auth_params = ur.expect_tlv(b'\x04')
    let priv_params = ur.expect_tlv(b'\x04')

    let has_auth = (msg_flags.to_int() & 0x01) != 0
    let has_priv = (msg_flags.to_int() & 0x02) != 0

    let auth_ok = if has_auth {
      if auth_params.length() != 12 {
        0
      } else {
        // Zero out auth_params copy in pkt to verify HMAC-SHA256-96
        let copy = Array::make(pkt.length(), b'\x00')
        for i = 0; i < pkt.length(); i = i + 1 {
          copy[i] = pkt[i]
        }
        let mut found = false
        for i = 0; i + 14 <= copy.length(); i = i + 1 {
          if !found && copy[i] == b'\x04' && copy[i + 1] == b'\x0c' {
            let mut matched = true
            for j = 0; j < 12; j = j + 1 {
              if copy[i + 2 + j] != auth_params[j] {
                matched = false
              }
            }
            if matched {
              for j = 0; j < 12; j = j + 1 {
                copy[i + 2 + j] = b'\x00'
              }
              found = true
            }
          }
        }
        let expected_mac = hmac_sha256(auth_key, copy)
        let mut diff = 0
        for j = 0; j < 12; j = j + 1 {
          diff = diff | (expected_mac[j].to_int() ^ auth_params[j].to_int())
        }
        if found && diff == 0 { 1 } else { 0 }
      }
    } else {
      1
    }

    let time_delta = if local_engine_time >= engine_time {
      local_engine_time - engine_time
    } else {
      engine_time - local_engine_time
    }

    let sec_status = usm_validate_v3(
      msg_flags.to_int() & 0x03,
      auth_ok,
      time_delta,
      pkt.length(),
    )
    if sec_status < 0 {
      return (sec_status, None)
    }

    let scoped_plain = if has_priv {
      let enc = mr.expect_tlv(b'\x04')
      let iv = build_aes_iv(engine_boots, engine_time, priv_params)
      aes128_cfb_crypt(priv_key, iv, enc, false)
    } else {
      let rest_len = mr.remaining()
      let raw = Array::make(rest_len, b'\x00')
      for i = 0; i < rest_len; i = i + 1 {
        raw[i] = mr.data[mr.pos + i]
      }
      raw
    }

    let scoped_pdu = decode_scoped_pdu(scoped_plain)
    (
      sec_status,
      Some({
        msg_id,
        msg_max_size,
        msg_flags,
        security_model,
        usm: {
          engine_id,
          engine_boots,
          engine_time,
          user_name,
          auth_params,
          priv_params,
        },
        scoped_pdu,
      }),
    )
  } catch {
    _ => (usm_validate_v3(0, 0, 0, 0), None)
  }
}

///|
/// WasmGC MIB-2 OID resolver using first-class typed-function-references closures
pub fn make_mib_resolvers() -> Array[(Array[UInt], (UInt) -> SnmpValue)] {
  let sys_descr : Array[Byte] = [
    b'g', b'l', b'o', b'r', b'p', b'-', b's', b'n', b'm', b'p', b'v', b'3',
  ]
  [
    ([1U, 3U, 6U, 1U, 2U, 1U, 1U, 1U, 0U], fn(_idx : UInt) { OctetStr(sys_descr) }),
    ([1U, 3U, 6U, 1U, 2U, 1U, 1U, 3U, 0U], fn(idx : UInt) { TimeTicks(420000U + idx * 17U) }),
    ([1U, 3U, 6U, 1U, 2U, 1U, 2U, 2U, 1U, 10U], fn(idx : UInt) {
      Counter64(1048576UL * (idx.to_uint64() + 1UL))
    }),
    ([1U, 3U, 6U, 1U, 2U, 1U, 2U, 2U, 1U, 5U], fn(idx : UInt) {
      Gauge32(1000000000U + idx * 1000U)
    }),
  ]
}

fn oid_matches_prefix(oid : Array[UInt], prefix : Array[UInt]) -> Bool {
  if oid.length() < prefix.length() {
    return false
  }
  for i = 0; i < prefix.length(); i = i + 1 {
    if oid[i] != prefix[i] {
      return false
    }
  }
  true
}

pub fn resolve_varbind_oid(
  resolvers : Array[(Array[UInt], (UInt) -> SnmpValue)],
  oid : Array[UInt],
) -> SnmpValue {
  for entry in resolvers {
    let (prefix, cb) = entry
    if oid_matches_prefix(oid, prefix) {
      let idx = if oid.length() > prefix.length() {
        oid[oid.length() - 1]
      } else {
        0U
      }
      return cb(idx)
    }
  }
  NullVal
}
