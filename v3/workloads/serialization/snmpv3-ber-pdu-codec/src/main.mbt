///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_bytes(h0 : UInt64, bs : Array[Byte]) -> UInt64 {
  let mut h = h0
  for b in bs {
    h = mix64(h, b.to_uint64())
  }
  h
}

fn hash_snmp_val(h0 : UInt64, v : SnmpValue) -> UInt64 {
  match v {
    Int32Val(x) => mix64(h0, x.to_uint64() ^ 0x10UL)
    Counter32(x) => mix64(h0, x.to_uint64() ^ 0x20UL)
    Gauge32(x) => mix64(h0, x.to_uint64() ^ 0x30UL)
    TimeTicks(x) => mix64(h0, x.to_uint64() ^ 0x40UL)
    Counter64(x) => mix64(h0, x ^ 0x50UL)
    OctetStr(bs) => hash_bytes(mix64(h0, bs.length().to_uint64()), bs)
    OidVal(arcs) => {
      let mut h = h0
      for a in arcs {
        h = mix64(h, a.to_uint64())
      }
      h
    }
    NullVal => mix64(h0, 0x99UL)
  }
}

pub fn benchmark() -> UInt64 {
  let engine_id : Array[Byte] = [
    b'\x80', b'\x00', b'\x1f', b'\x88', b'\x80', b'\x55', b'\xaa', b'\x11', b'\x22',
  ]
  let auth_pass : Array[Byte] = [b's', b'n', b'm', b'p', b'-', b'a', b'u', b't', b'h', b'-', b'k', b'e', b'y']
  let priv_pass : Array[Byte] = [b's', b'n', b'm', b'p', b'-', b'p', b'r', b'i', b'v', b'-', b'k', b'e', b'y']

  let auth_kul = usm_localize_key(auth_pass, engine_id)
  let priv_kul = usm_localize_key(priv_pass, engine_id)
  let priv_key = Array::make(16, b'\x00')
  for i = 0; i < 16; i = i + 1 {
    priv_key[i] = priv_kul[i]
  }

  let resolvers = make_mib_resolvers()
  let mut acc = 0xcbf29ce484222325UL

  let query_oids : Array[Array[UInt]] = [
    [1U, 3U, 6U, 1U, 2U, 1U, 1U, 1U, 0U],
    [1U, 3U, 6U, 1U, 2U, 1U, 1U, 3U, 0U],
    [1U, 3U, 6U, 1U, 2U, 1U, 2U, 2U, 1U, 10U, 1U],
    [1U, 3U, 6U, 1U, 2U, 1U, 2U, 2U, 1U, 10U, 2U],
    [1U, 3U, 6U, 1U, 2U, 1U, 2U, 2U, 1U, 5U, 1U],
  ]

  let sec_levels : Array[Byte] = [b'\x04', b'\x05', b'\x07']
  for round = 0; round < 6; round = round + 1 {
    let flags = sec_levels[round % 3]
    let pdu_tag = if round % 2 == 0 { b'\xa2' } else { b'\xa0' }

    let varbinds : Array[VarBind] = []
    for i = 0; i < query_oids.length(); i = i + 1 {
      let oid = query_oids[i]
      let val = if pdu_tag == b'\xa2' {
        resolve_varbind_oid(resolvers, oid)
      } else {
        NullVal
      }
      varbinds.push({ oid, val })
    }

    let salt : Array[Byte] = Array::make(8, b'\x00')
    for i = 0; i < 8; i = i + 1 {
      salt[i] = ((round * 37 + i * 19 + 7) & 0xff).to_byte()
    }

    let msg : SnmpV3Message = {
      msg_id: 1000 + round,
      msg_max_size: 65507,
      msg_flags: flags,
      security_model: 3,
      usm: {
        engine_id,
        engine_boots: 12,
        engine_time: 50000 + round * 10,
        user_name: [b'o', b'p', b's', b'-', b'a', b'd', b'm', b'i', b'n'],
        auth_params: [],
        priv_params: salt,
      },
      scoped_pdu: {
        context_engine_id: engine_id,
        context_name: [b'd', b'e', b'f', b'a', b'u', b'l', b't'],
        pdu_tag,
        request_id: 900 + round,
        error_status: 0,
        error_index: 0,
        varbinds,
      },
    }

    let wire = encode_snmpv3_message(msg, auth_kul, priv_key)
    acc = hash_bytes(mix64(acc, wire.length().to_uint64()), wire)

    let (status, decoded_opt) = decode_and_verify_snmpv3(
      wire,
      auth_kul,
      priv_key,
      50000 + round * 10 + 3,
    )
    if status < 0 {
      return 0xdead0001UL
    }
    match decoded_opt {
      Some(dec) => {
        acc = mix64(acc, status.to_uint64())
        acc = mix64(acc, dec.msg_id.to_uint64())
        for vb in dec.scoped_pdu.varbinds {
          for a in vb.oid {
            acc = mix64(acc, a.to_uint64())
          }
          acc = hash_snmp_val(acc, vb.val)
        }
      }
      None => return 0xdead0002UL
    }

    // Negative check 1: tamper encrypted/authenticated message -> Wasm $exn_auth_fail (-1003)
    if (flags.to_int() & 0x01) != 0 {
      let tampered = Array::make(wire.length(), b'\x00')
      for i = 0; i < wire.length(); i = i + 1 {
        tampered[i] = wire[i]
      }
      tampered[tampered.length() - 3] = (tampered[tampered.length() - 3].to_int() ^ 0x55).to_byte()
      let (err_st, _) = decode_and_verify_snmpv3(
        tampered,
        auth_kul,
        priv_key,
        50000 + round * 10 + 3,
      )
      acc = mix64(acc, err_st.to_uint64())
    }

    // Negative check 2: expired engineTime (>150s replay window) -> Wasm $exn_time_window (-2xxx)
    if (flags.to_int() & 0x01) != 0 {
      let (time_st, _) = decode_and_verify_snmpv3(
        wire,
        auth_kul,
        priv_key,
        50000 + round * 10 + 300,
      )
      acc = mix64(acc, time_st.to_uint64())
    }
  }

  // Negative check 3: truncated BER -> BerError caught -> Wasm $exn_ber_bounds (-3000)
  let (ber_st, _) = decode_and_verify_snmpv3([b'\x30', b'\x20', b'\x02'], auth_kul, priv_key, 50000)
  mix64(acc, ber_st.to_uint64())
}
