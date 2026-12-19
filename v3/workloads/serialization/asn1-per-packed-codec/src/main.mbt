///|
fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let next = state + 0x9e3779b97f4a7c15UL
  let mut z = next
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  (z ^ (z >> 31), next)
}

///|
fn field(
  name : String,
  schema : SchemaNode,
  optional : Bool,
  is_ext : Bool,
) -> SeqField {
  { name, schema, optional, is_ext }
}

///|
fn alt(tag_name : String, schema : SchemaNode, is_ext : Bool) -> ChoiceAlt {
  { tag_name, schema, is_ext }
}

///|
/// 5G NR / LTE RRC-style message schema with CHOICE, SEQUENCE, extensions, and constrained integers.
fn build_rrc_schema() -> SchemaNode {
  let srb_cfg = SSequence(
    [
      field("srb-Identity", SInt(Constrained(1L, 2L, false)), false, false),
      field("rlc-PollRetransmit", SEnum(12, 4, true), true, false),
      field("maxRetxThreshold", SEnum(8, 0, false), false, false),
      field("reorderingTimer", SInt(Constrained(0L, 200L, true)), true, true),
    ],
    true,
  )
  let drb_cfg = SSequence(
    [
      field("drb-Identity", SInt(Constrained(1L, 32L, false)), false, false),
      field("eps-BearerId", SInt(Constrained(0L, 15L, false)), true, false),
      field("pdcp-SN-Size", SInt(Constrained(12L, 18L, false)), false, false),
      field("qci-Class", SInt(Constrained(1L, 255L, false)), false, false),
      field("fiveQI-Ext", SInt(Constrained(0L, 255L, false)), true, true),
    ],
    true,
  )
  let rrc_setup = SSequence(
    [
      field("rrc-TransactionId", SInt(Constrained(0L, 3L, false)), false, false),
      field("srb-List", SSequenceOf(srb_cfg, Range(1, 2, false)), false, false),
      field("drb-List", SSequenceOf(drb_cfg, Range(0, 32, false)), true, false),
      field("ue-IdentityMask", SBitString(Fixed(40)), false, false),
      field("cellGroupName", SIA5String(Range(4, 24, true)), true, false),
      field("crnti-Fixed5", SInt(Constrained(5L, 5L, false)), false, false), // 0-bit range!
      field("slice-NSSAI", SOctetString(Range(1, 8, false)), true, true),
    ],
    true,
  )
  let rrc_reject = SSequence(
    [
      field("waitTime", SInt(Constrained(1L, 16L, false)), false, false),
      field("deprioritisationReq", SBool, true, false),
      field("rejectReason", SIA5String(Range(3, 16, false)), true, true),
    ],
    true,
  )
  let rrc_release = SSequence(
    [
      field("releaseCause", SEnum(4, 2, true), false, false),
      field("redirectCarrier", SInt(Constrained(0L, 262143L, false)), true, false),
      field("idleTimer", SInt(SemiConstrained(0L, false)), true, true),
    ],
    true,
  )
  SChoice(
    [
      alt("rrcSetup", rrc_setup, false),
      alt("rrcReject", rrc_reject, false),
      alt("rrcRelease", rrc_release, true),
    ],
    true,
  )
}

///|
/// V2X ITS Cooperative Awareness Message (CAM)-style schema.
fn build_cam_schema() -> SchemaNode {
  let path_point = SSequence(
    [
      field("deltaLat", SInt(Constrained(-131071L, 131072L, false)), false, false),
      field("deltaLon", SInt(Constrained(-131071L, 131072L, false)), false, false),
      field("deltaAlt", SInt(Constrained(-12700L, 12800L, false)), true, false),
    ],
    false,
  )
  let cam_body = SSequence(
    [
      field("stationId", SInt(Constrained(0L, 4294967295L, false)), false, false),
      field("genDeltaTime", SInt(Constrained(0L, 65535L, false)), false, false),
      field("stationType", SInt(Constrained(0L, 255L, false)), false, false),
      field("latitude", SInt(Constrained(-900000000L, 900000001L, false)), false, false),
      field("longitude", SInt(Constrained(-1800000000L, 1800000001L, false)), false, false),
      field("heading", SInt(Constrained(0L, 3601L, false)), false, false),
      field("speed", SInt(Constrained(0L, 16383L, false)), false, false),
      field("vehicleRole", SEnum(7, 3, true), true, false),
      field("plateDigits", SNumericString(Range(4, 12, false)), true, false),
      field("pathHistory", SSequenceOf(path_point, Range(0, 40, false)), true, false),
      field("emergencyLights", SBitString(Range(2, 16, false)), true, true),
    ],
    true,
  )
  cam_body
}

///|
/// Large telemetry batch schema exercising multi-byte length determinants and fragmentation.
fn build_batch_schema() -> SchemaNode {
  let sample = SSequence(
    [
      field("tsDelta", SInt(Constrained(0L, 1023L, false)), false, false),
      field("sensorId", SInt(Constrained(0L, 63L, false)), false, false),
      field("valid", SBool, false, false),
      field("reading", SInt(Unconstrained), false, false),
    ],
    false,
  )
  SSequence(
    [
      field("batchSeq", SInt(Constrained(0L, 65535L, false)), false, false),
      field("samples", SSequenceOf(sample, Unconstrained), false, false),
      field("blob", SOctetString(Unconstrained), false, false),
    ],
    false,
  )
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
fn gen_ia5(rng : UInt64, len : Int) -> (String, UInt64) {
  let sb = StringBuilder::new()
  let mut st = rng
  for i = 0; i < len; i = i + 1 {
    let (v, next) = splitmix64(st)
    st = next
    let c = 65 + (v % 26UL).to_int()
    sb.write_char(Int::unsafe_to_char(c))
  }
  (sb.to_string(), st)
}

///|
fn gen_numeric(rng : UInt64, len : Int) -> (String, UInt64) {
  let sb = StringBuilder::new()
  let mut st = rng
  for i = 0; i < len; i = i + 1 {
    let (v, next) = splitmix64(st)
    st = next
    let d = (v % 11UL).to_int()
    let ch = if d == 10 { ' ' } else { Int::unsafe_to_char(48 + d) }
    sb.write_char(ch)
  }
  (sb.to_string(), st)
}

///|
fn gen_rrc_value(rng : UInt64, idx : Int) -> (AsnValue, UInt64) {
  let mut st = rng
  let mode = idx % 3
  if mode == 0 {
    let (tid, s1) = splitmix64(st)
    st = s1
    let (mask_b, s2) = gen_bytes(st, 5)
    st = s2
    let (cell_name, s3) = gen_ia5(st, 10 + (idx % 8))
    st = s3
    let (nssai, s4) = gen_bytes(st, 4)
    st = s4
    let srb1 = VSeq([
      Some(VInt(1L)),
      Some(VEnum(idx % 14)),
      Some(VEnum(idx % 8)),
      if idx % 2 == 0 { Some(VInt(150L)) } else { None },
    ])
    let drbs : Array[AsnValue] = []
    let ndrb = 1 + (idx % 4)
    for d = 0; d < ndrb; d = d + 1 {
      let (qci, s5) = splitmix64(st)
      st = s5
      drbs.push(
        VSeq([
          Some(VInt((d + 1).to_int64())),
          if d % 2 == 0 { Some(VInt(((d + 5) % 16).to_int64())) } else { None },
          Some(VInt(12L + ((d % 7).to_int64()))),
          Some(VInt((1UL + (qci % 254UL)).to_int64())),
          if idx % 3 == 0 { Some(VInt(9L)) } else { None },
        ]),
      )
    }
    let val = VChoice(
      0,
      VSeq([
        Some(VInt((tid & 3UL).to_int64())),
        Some(VSeqOf([srb1])),
        Some(VSeqOf(drbs)),
        Some(VBits(mask_b, 40)),
        Some(VStr(cell_name)),
        Some(VInt(5L)),
        if idx % 4 == 0 { Some(VOctets(nssai)) } else { None },
      ]),
    )
    (val, st)
  } else if mode == 1 {
    let (wt, s1) = splitmix64(st)
    st = s1
    let (reason, s2) = gen_ia5(st, 6)
    st = s2
    let val = VChoice(
      1,
      VSeq([
        Some(VInt(1L + (wt % 16UL).to_int64())),
        Some(VBool((idx & 1) == 0)),
        if idx % 2 == 0 { Some(VStr(reason)) } else { None },
      ]),
    )
    (val, st)
  } else {
    let (carr, s1) = splitmix64(st)
    st = s1
    let val = VChoice(
      2,
      VSeq([
        Some(VEnum(idx % 6)),
        Some(VInt((carr % 262144UL).to_int64())),
        Some(VInt(300L + (idx * 37).to_int64())),
      ]),
    )
    (val, st)
  }
}

///|
fn gen_cam_value(rng : UInt64, idx : Int) -> (AsnValue, UInt64) {
  let mut st = rng
  let (r1, s1) = splitmix64(st)
  let (r2, s2) = splitmix64(s1)
  let (r3, s3) = splitmix64(s2)
  let (plate, s4) = gen_numeric(s3, 6 + (idx % 5))
  st = s4
  let pts : Array[AsnValue] = []
  let npts = 2 + (idx % 8)
  for p = 0; p < npts; p = p + 1 {
    let (dx, sp1) = splitmix64(st)
    let (dy, sp2) = splitmix64(sp1)
    st = sp2
    pts.push(
      VSeq([
        Some(VInt(((dx % 200000UL).to_int64()) - 100000L)),
        Some(VInt(((dy % 200000UL).to_int64()) - 100000L)),
        if p % 2 == 0 { Some(VInt(((p * 31) - 100).to_int64())) } else { None },
      ]),
    )
  }
  let (ebits, s5) = gen_bytes(st, 2)
  st = s5
  let val = VSeq([
    Some(VInt((r1 & 0xFFFFFFFFUL).to_int64())),
    Some(VInt((r2 & 0xFFFFUL).to_int64())),
    Some(VInt((r3 & 0xFFUL).to_int64())),
    Some(VInt(((r1 % 1800000000UL).to_int64()) - 900000000L)),
    Some(VInt(((r2 % 3600000000UL).to_int64()) - 1800000000L)),
    Some(VInt((r3 % 3602UL).to_int64())),
    Some(VInt(((r1 >> 16) % 16384UL).to_int64())),
    Some(VEnum(idx % 10)),
    Some(VStr(plate)),
    Some(VSeqOf(pts)),
    if idx % 3 == 0 { Some(VBits(ebits, 11)) } else { None },
  ])
  (val, st)
}

///|
pub fn benchmark() -> UInt64 {
  let mut acc = 14695981039346656037UL
  let mut rng = 0x517cc1b727220a95UL

  let rrc_schema = build_rrc_schema()
  let cam_schema = build_cam_schema()
  let batch_schema = build_batch_schema()

  // 1. Verify exact theoretical bit-packing counts on constrained primitives
  let tiny_schema = SSequence(
    [
      field("a", SInt(Constrained(0L, 7L, false)), false, false), // 3 bits
      field("b", SInt(Constrained(5L, 5L, false)), false, false), // 0 bits
      field("c", SBool, false, false), // 1 bit
      field("d", SInt(Constrained(10L, 25L, false)), false, false), // 4 bits
    ],
    false,
  )
  let tiny_val = VSeq([Some(VInt(6L)), Some(VInt(5L)), Some(VBool(true)), Some(VInt(19L))])
  try {
    let (tiny_bytes, tiny_bits) = encode_uper(tiny_schema, tiny_val)
    if tiny_bits != 8 || tiny_bytes.length() != 1 {
      return 0xDEAD0001UL
    }
    let tiny_dec = decode_uper(tiny_bytes, tiny_schema)
    if not(asn_eq(tiny_val, tiny_dec)) {
      return 0xDEAD0002UL
    }
    acc = fnv_mix_bytes(fnv_mix_u64(acc, tiny_bits.to_uint64()), tiny_bytes)
  } catch {
    _ => return 0xDEAD0003UL
  }

  // 2. Encode, decode, re-encode 80 RRC messages
  for i = 0; i < 80; i = i + 1 {
    let (v, next_rng) = gen_rrc_value(rng, i)
    rng = next_rng
    try {
      let (wire1, bits1) = encode_uper(rrc_schema, v)
      let dec = decode_uper(wire1, rrc_schema)
      if not(asn_eq(v, dec)) {
        return 0xDEAD1000UL | i.to_uint64()
      }
      let (wire2, bits2) = encode_uper(rrc_schema, dec)
      if bits1 != bits2 || wire1 != wire2 {
        return 0xDEAD2000UL | i.to_uint64()
      }
      acc = fnv_mix_u64(acc, bits1.to_uint64())
      acc = fnv_mix_bytes(acc, wire1)
      acc = asn_hash(acc, dec)
    } catch {
      _ => return 0xDEAD3000UL | i.to_uint64()
    }
  }

  // 3. Encode, decode, re-encode 80 V2X CAM messages
  for i = 0; i < 80; i = i + 1 {
    let (v, next_rng) = gen_cam_value(rng, i)
    rng = next_rng
    try {
      let (wire1, bits1) = encode_uper(cam_schema, v)
      let dec = decode_uper(wire1, cam_schema)
      if not(asn_eq(v, dec)) {
        return 0xDEAD4000UL | i.to_uint64()
      }
      let (wire2, bits2) = encode_uper(cam_schema, dec)
      if bits1 != bits2 || wire1 != wire2 {
        return 0xDEAD5000UL | i.to_uint64()
      }
      acc = fnv_mix_u64(acc, bits1.to_uint64())
      acc = fnv_mix_bytes(acc, wire1)
    } catch {
      _ => return 0xDEAD6000UL | i.to_uint64()
    }
  }

  // 4. Exercise 2-byte length determinant (>127 items) and >16KB fragmented OCTET STRING
  let samples : Array[AsnValue] = []
  for i = 0; i < 200; i = i + 1 {
    let (r, next_rng) = splitmix64(rng)
    rng = next_rng
    let signed_r = (r.reinterpret_as_int64() >> 12) * (if (i & 1) == 0 { 1L } else { -1L })
    samples.push(
      VSeq([
        Some(VInt((i * 5 % 1024).to_int64())),
        Some(VInt((i % 64).to_int64())),
        Some(VBool((i & 1) == 0)),
        Some(VInt(signed_r)),
      ]),
    )
  }
  let (big_blob, next_rng) = gen_bytes(rng, 20000)
  rng = next_rng
  let batch_val = VSeq([
    Some(VInt(4242L)),
    Some(VSeqOf(samples)),
    Some(VOctets(big_blob)),
  ])
  try {
    let (b_wire1, b_bits1) = encode_uper(batch_schema, batch_val)
    let b_dec = decode_uper(b_wire1, batch_schema)
    if not(asn_eq(batch_val, b_dec)) {
      return 0xDEAD7001UL
    }
    let (b_wire2, b_bits2) = encode_uper(batch_schema, b_dec)
    if b_bits1 != b_bits2 || b_wire1 != b_wire2 {
      return 0xDEAD7002UL
    }
    acc = fnv_mix_u64(acc, b_bits1.to_uint64())
    acc = fnv_mix_bytes(acc, b_wire1)
  } catch {
    _ => return 0xDEAD7003UL
  }

  // 5. Negative/error-handling checks: truncated bitstream & invalid enum/char must raise PerError
  let mut err_count = 0
  try {
    let _ = decode_uper(b"\x80", cam_schema)
  } catch {
    UnexpectedEof => err_count += 1
    _ => ()
  }
  try {
    let _ = encode_uper(SInt(Constrained(10L, 20L, false)), VInt(25L))
  } catch {
    InvalidValue(_) => err_count += 1
    _ => ()
  }
  try {
    let _ = encode_uper(SNumericString(Fixed(3)), VStr("12A"))
  } catch {
    InvalidValue(_) => err_count += 1
    _ => ()
  }
  if err_count != 3 {
    return 0xDEAD8000UL | err_count.to_uint64()
  }
  acc = fnv_mix_u64(acc, err_count.to_uint64())
  acc
}
