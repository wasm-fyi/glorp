///|
fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let next = state + 0x9e3779b97f4a7c15UL
  let mut z = next
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  (z ^ (z >> 31), next)
}

///|
fn avp(code : UInt, flags : Int, value : AvpValue) -> Avp {
  { code, flags, vendor_id: None, value }
}

///|
fn vavp(code : UInt, vendor_id : UInt, flags : Int, value : AvpValue) -> Avp {
  { code, flags: flags | 0x80, vendor_id: Some(vendor_id), value }
}

///|
fn ipv4_addr(a : Int, b : Int, c : Int, d : Int) -> AvpValue {
  Address(1, Bytes::from_array([a.to_byte(), b.to_byte(), c.to_byte(), d.to_byte()]))
}

///|
fn build_cer_message(seq : UInt) -> DiameterMessage {
  let host = "dra-edge-" + seq.to_string() + ".core.net"
  let realm = "core.net"
  let vs_app = avp(260U, 0x40, Grouped([
    avp(266U, 0x40, Unsigned32(10415U)),
    avp(258U, 0x40, Unsigned32(16777251U)),
  ]))
  {
    header: {
      version: 1,
      flags: 0x80, // Request
      cmd_code: 257, // Capabilities-Exchange
      app_id: 0U,
      hop_by_hop: 0x10000000U + seq,
      end_to_end: 0x20000000U + seq,
    },
    avps: [
      avp(264U, 0x40, DiameterIdentity(host)),
      avp(296U, 0x40, DiameterIdentity(realm)),
      avp(257U, 0x40, ipv4_addr(10, 42, (seq % 250U).reinterpret_as_int(), 7)),
      avp(266U, 0x40, Unsigned32(10415U)),
      avp(269U, 0x00, DiameterIdentity("glorp-diameter-aaa")),
      avp(278U, 0x40, Unsigned32(1700000000U + seq)),
      avp(265U, 0x40, Unsigned32(10415U)),
      avp(258U, 0x40, Unsigned32(4U)),
      vs_app,
      avp(267U, 0x00, Unsigned32(60703U)),
    ],
  }
}

///|
fn build_ccr_message(seq : UInt, octets : UInt64) -> DiameterMessage {
  let sid = "ocs-node.net;170000;" + seq.to_string()
  let imsi = "0010100000" + (10000U + (seq % 90000U)).to_string()
  let sub_id = avp(443U, 0x40, Grouped([
    avp(450U, 0x40, Unsigned32(1U)), // END_USER_IMSI
    avp(444U, 0x40, DiameterIdentity(imsi)),
  ]))
  let rsu = avp(437U, 0x40, Grouped([
    avp(420U, 0x40, Unsigned64(octets)),
  ]))
  let mscc = avp(456U, 0x40, Grouped([
    rsu,
    avp(432U, 0x40, Unsigned32(100U + (seq % 10U))),
    avp(439U, 0x40, Unsigned32(1U)),
  ]))
  let proxy_info = avp(284U, 0x40, Grouped([
    avp(264U, 0x40, DiameterIdentity("proxy-01.edge.net")),
    avp(33U, 0x00, OctetString(b"\xde\xad\xbe\xef\x01")),
  ]))
  {
    header: {
      version: 1,
      flags: 0xC0, // R + P (Proxiable)
      cmd_code: 272, // Credit-Control
      app_id: 4U,
      hop_by_hop: 0x30000000U + seq,
      end_to_end: 0x40000000U + seq,
    },
    avps: [
      avp(263U, 0x40, DiameterIdentity(sid)),
      avp(264U, 0x40, DiameterIdentity("pgw-01.core.net")),
      avp(296U, 0x40, DiameterIdentity("core.net")),
      avp(283U, 0x40, DiameterIdentity("ocs.net")),
      avp(258U, 0x40, Unsigned32(4U)),
      avp(461U, 0x40, DiameterIdentity("32251@3gpp.org")),
      avp(416U, 0x40, Unsigned32(2U)), // UPDATE_REQUEST
      avp(415U, 0x40, Unsigned32(seq % 64U)),
      avp(55U, 0x40, Time(1700001000U + seq)),
      sub_id,
      mscc,
      proxy_info,
    ],
  }
}

///|
fn build_s6a_ulr_message(seq : UInt) -> DiameterMessage {
  let sid = "mme1.epc.net;900;" + seq.to_string()
  let plmn = Bytes::from_array([b'\x00', b'\xf1', b'\x10']) // 3 bytes -> tests 1-byte padding!
  {
    header: {
      version: 1,
      flags: 0xC0,
      cmd_code: 316, // Update-Location
      app_id: 16777251U, // 3GPP S6a
      hop_by_hop: 0x50000000U + seq,
      end_to_end: 0x60000000U + seq,
    },
    avps: [
      avp(263U, 0x40, DiameterIdentity(sid)),
      avp(264U, 0x40, DiameterIdentity("mme1.epc.net")),
      avp(296U, 0x40, DiameterIdentity("epc.net")),
      avp(293U, 0x40, DiameterIdentity("hss1.epc.net")),
      avp(283U, 0x40, DiameterIdentity("epc.net")),
      avp(277U, 0x40, Unsigned32(1U)), // NO_STATE_MAINTAINED
      avp(1U, 0x40, OctetString(b"001010123456789")),
      vavp(1405U, 10415U, 0x40, Unsigned32(0x22U)),
      vavp(1407U, 10415U, 0x40, OctetString(plmn)),
      vavp(1424U, 10415U, 0x80, Unsigned64(150000000UL)),
      vavp(1425U, 10415U, 0x80, Unsigned64(300000000UL)),
      avp(411U, 0x40, Integer32(-420)),
      avp(412U, 0x00, Integer64(-9876543210123L)),
      avp(413U, 0x00, Float32(1.25)),
      avp(414U, 0x00, Float64(3.14159265358979)),
    ],
  }
}

///|
fn answer_from_request(
  req : DiameterMessage,
  result_code : UInt,
) -> DiameterMessage {
  let ans_avps : Array[Avp] = []
  for i = 0; i < req.avps.length(); i = i + 1 {
    if req.avps[i].code == 263U {
      ans_avps.push(req.avps[i])
    }
  }
  ans_avps.push(avp(268U, 0x40, Unsigned32(result_code)))
  ans_avps.push(avp(264U, 0x40, DiameterIdentity("hss-ocs.core.net")))
  ans_avps.push(avp(296U, 0x40, DiameterIdentity("core.net")))
  if req.header.cmd_code == 272 {
    ans_avps.push(
      avp(456U, 0x40, Grouped([
        avp(431U, 0x40, Grouped([avp(420U, 0x40, Unsigned64(10485760UL))])),
        avp(268U, 0x40, Unsigned32(2001U)),
      ])),
    )
  }
  {
    header: {
      version: 1,
      flags: req.header.flags & 0x40, // clear R bit, keep P bit
      cmd_code: req.header.cmd_code,
      app_id: req.header.app_id,
      hop_by_hop: req.header.hop_by_hop,
      end_to_end: req.header.end_to_end,
    },
    avps: ans_avps,
  }
}

///|
pub fn benchmark() -> UInt64 {
  let dict = build_diameter_dictionary()
  let mut acc = 14695981039346656037UL
  let mut rng = 0x123456789abcdef0UL

  for i = 0; i < 60; i = i + 1 {
    let (r, next_rng) = splitmix64(rng)
    rng = next_rng
    let seq = i.reinterpret_as_uint()
    let req = if i % 3 == 0 {
      build_cer_message(seq)
    } else if i % 3 == 1 {
      build_ccr_message(seq, (r & 0xFFFFFFFUL) + 1024UL)
    } else {
      build_s6a_ulr_message(seq)
    }

    try {
      let wire1 = encode_diameter_message(req)
      if (wire1.length() % 4) != 0 {
        return 0xDEAD0001UL
      }
      let dec = decode_diameter_message(wire1, dict)
      if !msg_eq(req, dec) {
        return 0xDEAD1000UL | i.to_uint64()
      }
      let wire2 = encode_diameter_message(dec)
      if wire1 != wire2 {
        return 0xDEAD2000UL | i.to_uint64()
      }
      let ans = answer_from_request(dec, 2001U)
      let ans_wire = encode_diameter_message(ans)
      let ans_dec = decode_diameter_message(ans_wire, dict)
      if !msg_eq(ans, ans_dec) {
        return 0xDEAD3000UL | i.to_uint64()
      }
      acc = fnv_bytes(acc, wire1)
      acc = fnv_bytes(acc, ans_wire)
      acc = hash_avp_tree(acc, dec.avps)
    } catch {
      _ => return 0xDEAD4000UL | i.to_uint64()
    }
  }

  // Negative protocol validation checks
  let mut rej = 0
  // 1) Unknown AVP with Mandatory (M=1) flag must raise UnsupportedMandatoryAvp
  let bad_m_msg : DiameterMessage = {
    header: {
      version: 1,
      flags: 0x80,
      cmd_code: 280,
      app_id: 0U,
      hop_by_hop: 1U,
      end_to_end: 2U,
    },
    avps: [avp(99999U, 0x40, OctetString(b"bad"))],
  }
  try {
    let bad_wire = encode_diameter_message(bad_m_msg)
    let _ = decode_diameter_message(bad_wire, dict)
  } catch {
    UnsupportedMandatoryAvp(99999U, 0U) => rej += 1
    _ => ()
  }

  // 2) Unknown AVP WITHOUT Mandatory (M=0) flag must succeed
  let ok_opt_msg : DiameterMessage = {
    header: {
      version: 1,
      flags: 0x80,
      cmd_code: 280,
      app_id: 0U,
      hop_by_hop: 3U,
      end_to_end: 4U,
    },
    avps: [avp(99999U, 0x00, OctetString(b"opt-payload"))],
  }
  try {
    let opt_wire = encode_diameter_message(ok_opt_msg)
    let opt_dec = decode_diameter_message(opt_wire, dict)
    if msg_eq(ok_opt_msg, opt_dec) {
      rej += 1
    }
  } catch {
    _ => ()
  }

  // 3) Non-zero padding byte must raise NonZeroPadding
  try {
    let padded_msg : DiameterMessage = {
      header: {
        version: 1,
        flags: 0x80,
        cmd_code: 280,
        app_id: 0U,
        hop_by_hop: 5U,
        end_to_end: 6U,
      },
      avps: [avp(1U, 0x40, OctetString(b"ab"))], // 2 bytes + 2 bytes pad
    }
    let w = encode_diameter_message(padded_msg)
    let mut_arr : Array[Byte] = Array::make(w.length(), b'\x00')
    for k = 0; k < w.length(); k = k + 1 {
      mut_arr[k] = w[k]
    }
    mut_arr[w.length() - 1] = b'\xAA'
    let _ = decode_diameter_message(Bytes::from_array(mut_arr), dict)
  } catch {
    NonZeroPadding => rej += 1
    _ => ()
  }

  if rej != 3 {
    return 0xDEAD9000UL | rej.to_uint64()
  }
  fnv_u64(acc, rej.to_uint64())
}
