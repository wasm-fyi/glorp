///|
pub suberror DiameterError {
  TruncatedPacket
  InvalidVersion(Int)
  InvalidMessageLength(Int)
  InvalidHeaderFlags(Int)
  InvalidAvpLength(Int)
  InvalidAvpFlags(Int)
  NonZeroPadding
  UnsupportedMandatoryAvp(UInt, UInt)
  MissingVendorId(UInt)
  UnexpectedVendorId(UInt)
  TypeDecodeError(String)
}

///|
pub enum AvpKind {
  KOctetString
  KInteger32
  KInteger64
  KUnsigned32
  KUnsigned64
  KFloat32
  KFloat64
  KDiameterIdentity
  KAddress
  KTime
  KGrouped
}

///|
pub enum MandatoryRule {
  Must
  May
  MustNot
}

///|
pub struct AvpSpec {
  code : UInt
  vendor_id : UInt
  kind : AvpKind
  mandatory : MandatoryRule
  must_vendor : Bool
}

///|
pub struct DiameterHeader {
  version : Int
  flags : Int // bit7=R, bit6=P, bit5=E, bit4=T
  cmd_code : Int // 24-bit
  app_id : UInt
  hop_by_hop : UInt
  end_to_end : UInt
}

///|
pub enum AvpValue {
  OctetString(Bytes)
  Integer32(Int)
  Integer64(Int64)
  Unsigned32(UInt)
  Unsigned64(UInt64)
  Float32(Float)
  Float64(Double)
  DiameterIdentity(String)
  Address(Int, Bytes) // 16-bit IANA address family + addr bytes
  Time(UInt)
  Grouped(Array[Avp])
}

///|
pub struct Avp {
  code : UInt
  flags : Int // bit7=V(0x80), bit6=M(0x40), bit5=P(0x20)
  vendor_id : UInt?
  value : AvpValue
}

///|
pub struct DiameterMessage {
  header : DiameterHeader
  avps : Array[Avp]
}

///|
pub fn avp_dict_key(vendor_id : UInt, code : UInt) -> UInt64 {
  (vendor_id.to_uint64() << 32) | code.to_uint64()
}

///|
pub fn build_diameter_dictionary() -> @hashmap.HashMap[UInt64, AvpSpec] {
  let d : @hashmap.HashMap[UInt64, AvpSpec] = @hashmap.new()
  let add = fn(
    code : UInt,
    vid : UInt,
    kind : AvpKind,
    mandatory : MandatoryRule,
    must_vendor : Bool,
  ) {
    d.set(avp_dict_key(vid, code), {
      code,
      vendor_id: vid,
      kind,
      mandatory,
      must_vendor,
    })
  }
  // Base RFC 6733 AVPs (vendor = 0)
  add(1U, 0U, KOctetString, Must, false) // User-Name
  add(8U, 0U, KAddress, Must, false) // Framed-IP-Address
  add(55U, 0U, KTime, Must, false) // Event-Timestamp
  add(257U, 0U, KAddress, Must, false) // Host-IP-Address
  add(258U, 0U, KUnsigned32, Must, false) // Auth-Application-Id
  add(259U, 0U, KUnsigned32, Must, false) // Acct-Application-Id
  add(260U, 0U, KGrouped, Must, false) // Vendor-Specific-Application-Id
  add(263U, 0U, KDiameterIdentity, Must, false) // Session-Id
  add(264U, 0U, KDiameterIdentity, Must, false) // Origin-Host
  add(265U, 0U, KUnsigned32, Must, false) // Supported-Vendor-Id
  add(266U, 0U, KUnsigned32, Must, false) // Vendor-Id
  add(267U, 0U, KUnsigned32, Must, false) // Firmware-Revision
  add(268U, 0U, KUnsigned32, Must, false) // Result-Code
  add(269U, 0U, KDiameterIdentity, May, false) // Product-Name
  add(277U, 0U, KUnsigned32, Must, false) // Auth-Session-State
  add(278U, 0U, KUnsigned32, Must, false) // Origin-State-Id
  add(282U, 0U, KDiameterIdentity, Must, false) // Route-Record
  add(283U, 0U, KDiameterIdentity, Must, false) // Destination-Realm
  add(284U, 0U, KGrouped, Must, false) // Proxy-Info
  add(293U, 0U, KDiameterIdentity, Must, false) // Destination-Host
  add(296U, 0U, KDiameterIdentity, Must, false) // Origin-Realm
  add(297U, 0U, KGrouped, Must, false) // Experimental-Result
  add(298U, 0U, KUnsigned32, Must, false) // Experimental-Result-Code
  add(299U, 0U, KUnsigned32, Must, false) // Inband-Security-Id
  add(33U, 0U, KOctetString, May, false) // Proxy-State
  // RFC 8506 Credit-Control AVPs (vendor = 0)
  add(415U, 0U, KUnsigned32, Must, false) // CC-Request-Number
  add(416U, 0U, KUnsigned32, Must, false) // CC-Request-Type
  add(420U, 0U, KUnsigned64, Must, false) // CC-Total-Octets
  add(432U, 0U, KUnsigned32, Must, false) // Rating-Group
  add(437U, 0U, KGrouped, Must, false) // Requested-Service-Unit
  add(431U, 0U, KGrouped, Must, false) // Granted-Service-Unit
  add(439U, 0U, KUnsigned32, Must, false) // Service-Identifier
  add(443U, 0U, KGrouped, Must, false) // Subscription-Id
  add(444U, 0U, KDiameterIdentity, Must, false) // Subscription-Id-Data
  add(450U, 0U, KUnsigned32, Must, false) // Subscription-Id-Type
  add(456U, 0U, KGrouped, Must, false) // Multiple-Services-Credit-Control
  add(461U, 0U, KDiameterIdentity, Must, false) // Service-Context-Id
  // 3GPP S6a AVPs (Vendor-ID = 10415)
  add(1400U, 10415U, KGrouped, Must, true) // Subscription-Data
  add(1405U, 10415U, KUnsigned32, Must, true) // ULR-Flags
  add(1406U, 10415U, KUnsigned32, Must, true) // ULA-Flags
  add(1407U, 10415U, KOctetString, Must, true) // Visited-PLMN-Id
  add(1424U, 10415U, KUnsigned64, May, true) // Max-Requested-Bandwidth-UL
  add(1425U, 10415U, KUnsigned64, May, true) // Max-Requested-Bandwidth-DL
  add(411U, 0U, KInteger32, Must, false) // CC-Correlation-Id / Signed Offset
  add(412U, 0U, KInteger64, May, false) // Signed Cost-Unit
  add(413U, 0U, KFloat32, May, false) // Tariff-Rate-F32
  add(414U, 0U, KFloat64, MustNot, false) // Tariff-Multiplier-F64 (MustNot M)
  d
}

///|
pub fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x ^ (x >> 27)
}

///|
pub fn fnv_bytes(h : UInt64, b : Bytes) -> UInt64 {
  let mut x = h
  for i = 0; i < b.length(); i = i + 1 {
    x = (x ^ b[i].to_int().to_uint64()) * 1099511628211UL
  }
  x
}

///|
pub fn avp_eq(a : Avp, b : Avp) -> Bool {
  if a.code != b.code || a.flags != b.flags || a.vendor_id != b.vendor_id {
    return false
  }
  match (a.value, b.value) {
    (OctetString(x), OctetString(y)) => x == y
    (Integer32(x), Integer32(y)) => x == y
    (Integer64(x), Integer64(y)) => x == y
    (Unsigned32(x), Unsigned32(y)) => x == y
    (Unsigned64(x), Unsigned64(y)) => x == y
    (Float32(x), Float32(y)) => x.reinterpret_as_uint() == y.reinterpret_as_uint()
    (Float64(x), Float64(y)) => x.reinterpret_as_uint64() == y.reinterpret_as_uint64()
    (DiameterIdentity(x), DiameterIdentity(y)) => x == y
    (Address(fx, ax), Address(fy, ay)) => fx == fy && ax == ay
    (Time(x), Time(y)) => x == y
    (Grouped(xs), Grouped(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        if !avp_eq(xs[i], ys[i]) {
          return false
        }
      }
      true
    }
    _ => false
  }
}

///|
pub fn msg_eq(a : DiameterMessage, b : DiameterMessage) -> Bool {
  if a.header.version != b.header.version ||
    a.header.flags != b.header.flags ||
    a.header.cmd_code != b.header.cmd_code ||
    a.header.app_id != b.header.app_id ||
    a.header.hop_by_hop != b.header.hop_by_hop ||
    a.header.end_to_end != b.header.end_to_end ||
    a.avps.length() != b.avps.length() {
    return false
  }
  for i = 0; i < a.avps.length(); i = i + 1 {
    if !avp_eq(a.avps[i], b.avps[i]) {
      return false
    }
  }
  true
}

///|
pub fn hash_avp_tree(h : UInt64, avps : Array[Avp]) -> UInt64 {
  let mut x = fnv_u64(h, avps.length().to_uint64())
  for i = 0; i < avps.length(); i = i + 1 {
    let a = avps[i]
    x = fnv_u64(x, a.code.to_uint64())
    x = fnv_u64(x, a.flags.to_uint64())
    match a.vendor_id {
      Some(v) => x = fnv_u64(x, v.to_uint64())
      None => ()
    }
    match a.value {
      OctetString(b) => x = fnv_bytes(x, b)
      Integer32(v) => x = fnv_u64(x, v.to_uint64())
      Integer64(v) => x = fnv_u64(x, v.reinterpret_as_uint64())
      Unsigned32(v) => x = fnv_u64(x, v.to_uint64())
      Unsigned64(v) => x = fnv_u64(x, v)
      Float32(v) => x = fnv_u64(x, v.reinterpret_as_uint().to_uint64())
      Float64(v) => x = fnv_u64(x, v.reinterpret_as_uint64())
      DiameterIdentity(s) =>
        for j = 0; j < s.length(); j = j + 1 {
          x = fnv_u64(x, s[j].to_int().to_uint64())
        }
      Address(fam, b) => x = fnv_bytes(fnv_u64(x, fam.to_uint64()), b)
      Time(t) => x = fnv_u64(x, t.to_uint64())
      Grouped(sub) => x = hash_avp_tree(x, sub)
    }
  }
  x
}
