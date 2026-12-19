{.push checks: off.}

const
  StunMagicCookie* = 0x2112A442'u32
  StunFingerprintXor* = 0x5354554E'u32 # "STUN"
  StunHeaderSize* = 20
  MaxStunAttrs* = 16
  MaxAttrValueBytes* = 64

  # STUN message types (RFC 8489 Section 5)
  MsgBindingRequest* = 0x0001'u16
  MsgBindingIndication* = 0x0011'u16
  MsgBindingSuccess* = 0x0101'u16
  MsgBindingError* = 0x0111'u16

  # STUN attribute types (RFC 8489 Section 14)
  AttrMappedAddress* = 0x0001'u16
  AttrUsername* = 0x0006'u16
  AttrMessageIntegrity* = 0x0008'u16
  AttrErrorCode* = 0x0009'u16
  AttrUnknownAttributes* = 0x000A'u16
  AttrRealm* = 0x0014'u16
  AttrNonce* = 0x0015'u16
  AttrXorMappedAddress* = 0x0020'u16
  AttrSoftware* = 0x8022'u16
  AttrAlternateServer* = 0x8023'u16
  AttrFingerprint* = 0x8028'u16

  FamilyIPv4* = 0x01'u8
  FamilyIPv6* = 0x02'u8

type
  StunAddr* = object
    family*: uint8
    port*: uint16
    ip*: array[16, uint8]

  StunAttr* = object
    attrType*: uint16
    length*: uint16
    value*: array[MaxAttrValueBytes, uint8]

  StunMessage* = object
    msgType*: uint16
    msgLen*: uint16
    cookie*: uint32
    txId*: array[12, uint8]
    attrCount*: int
    attrs*: array[MaxStunAttrs, StunAttr]
    hasXorMapped*: bool
    xorMapped*: StunAddr
    hasMapped*: bool
    mapped*: StunAddr
    hasErrorCode*: bool
    errorCode*: uint16
    hasIntegrity*: bool
    integrityOk*: bool
    hasFingerprint*: bool
    fingerprintOk*: bool
    fingerprintCrc*: uint32

proc readBe16*(buf: openArray[uint8]; off: int): uint16 {.inline.} =
  (uint16(buf[off]) shl 8) or uint16(buf[off + 1])

proc readBe32*(buf: openArray[uint8]; off: int): uint32 {.inline.} =
  (uint32(buf[off]) shl 24) or
  (uint32(buf[off + 1]) shl 16) or
  (uint32(buf[off + 2]) shl 8) or
  uint32(buf[off + 3])

proc writeBe16*(buf: var openArray[uint8]; off: int; v: uint16) {.inline.} =
  buf[off] = uint8((v shr 8) and 0xFF'u16)
  buf[off + 1] = uint8(v and 0xFF'u16)

proc writeBe32*(buf: var openArray[uint8]; off: int; v: uint32) {.inline.} =
  buf[off] = uint8((v shr 24) and 0xFF'u32)
  buf[off + 1] = uint8((v shr 16) and 0xFF'u32)
  buf[off + 2] = uint8((v shr 8) and 0xFF'u32)
  buf[off + 3] = uint8(v and 0xFF'u32)
