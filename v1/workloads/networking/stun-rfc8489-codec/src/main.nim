{.push checks: off.}

import stun_types, stun_codec

var
  gWire: array[512, uint8]
  gMsg: StunMessage
  gDecoded: StunMessage

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnv1aU64(hIn: uint64; v: uint64): uint64 {.inline.} =
  var h = hIn
  for s in 0 ..< 8:
    h = (h xor ((v shr uint64(s * 8)) and 0xFF'u64)) * 1099511628211'u64
  h

proc copyAscii(dst: var openArray[uint8]; s: string): int =
  let n = if s.len > dst.len: dst.len else: s.len
  for i in 0 ..< n:
    dst[i] = uint8(s[i])
  n

proc runKnownAnswerTests(): bool =
  var keyBuf: array[32, uint8]
  let keyLen = copyAscii(keyBuf, "glorp-stun-secret-key")

  # 1. RFC 8489 IPv4 XOR-MAPPED-ADDRESS verification: 192.0.2.1:32853
  #    port 32853 (0x8055) ^ 0x2112 = 0xA147
  #    IP 192.0.2.1 (0xC0000201) ^ 0x2112A442 = 0xE112A643
  var addr4 = StunAddr(family: FamilyIPv4, port: 32853'u16)
  addr4.ip[0] = 192; addr4.ip[1] = 0; addr4.ip[2] = 2; addr4.ip[3] = 1
  var tx: array[12, uint8]
  for i in 0 ..< 12: tx[i] = uint8(0x10 + i)

  var xorVal: array[MaxAttrValueBytes, uint8]
  if encodeXorMappedValue(addr4, tx, xorVal) != 8'u16: return false
  if xorVal[2] != 0xA1'u8 or xorVal[3] != 0x47'u8: return false
  if xorVal[4] != 0xE1'u8 or xorVal[5] != 0x12'u8 or xorVal[6] != 0xA6'u8 or xorVal[7] != 0x43'u8: return false

  var out4: StunAddr
  if not decodeXorMappedValue(xorVal, 8, tx, out4): return false
  if out4.port != 32853'u16 or out4.ip[0] != 192 or out4.ip[3] != 1: return false

  # 2. Full Binding Success Response with USERNAME, SOFTWARE, XOR-MAPPED-ADDRESS (IPv6),
  #    MESSAGE-INTEGRITY, and FINGERPRINT
  gMsg = StunMessage(msgType: MsgBindingSuccess, cookie: StunMagicCookie, txId: tx)
  var strBuf: array[MaxAttrValueBytes, uint8]
  let uLen = copyAscii(strBuf, "user-alpha")
  if not addAttr(gMsg, AttrUsername, strBuf, uLen): return false
  let sLen = copyAscii(strBuf, "glorp-stun/1.0")
  if not addAttr(gMsg, AttrSoftware, strBuf, sLen): return false

  var addr6 = StunAddr(family: FamilyIPv6, port: 5060'u16)
  addr6.ip = [0x20'u8, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
  if not addXorMappedAttr(gMsg, addr6): return false

  let wLen = encodeStunMessage(gMsg, true, keyBuf, keyLen, true, gWire, gWire.len)
  if wLen <= StunHeaderSize: return false

  if not decodeStunMessage(gWire, wLen, keyBuf, keyLen, gDecoded): return false
  if not gDecoded.hasFingerprint or not gDecoded.fingerprintOk: return false
  if not gDecoded.hasIntegrity or not gDecoded.integrityOk: return false
  if not gDecoded.hasXorMapped or gDecoded.xorMapped.family != FamilyIPv6: return false
  if gDecoded.xorMapped.port != 5060'u16 or gDecoded.xorMapped.ip[15] != 1'u8: return false

  # 3. Tamper 1 bit in payload -> FINGERPRINT and MESSAGE-INTEGRITY must both detect it
  gWire[24] = gWire[24] xor 0x01'u8
  if not decodeStunMessage(gWire, wLen, keyBuf, keyLen, gDecoded): return false
  if gDecoded.fingerprintOk or gDecoded.integrityOk: return false

  true

proc benchmark*(): uint64 {.exportc.} =
  if not runKnownAnswerTests():
    return 0xDEAD0001'u64

  var keyBuf: array[32, uint8]
  let keyLen = copyAscii(keyBuf, "ice-ufrag:pwd-2026-glorp")
  var rng = 0x848957691234ABCD'u64
  var hash = 14695981039346656037'u64

  var scratch: array[MaxAttrValueBytes, uint8]

  for idx in 0 ..< 64:
    let r1 = splitmix64(rng)
    let r2 = splitmix64(rng)
    gMsg = StunMessage(cookie: StunMagicCookie)
    for k in 0 ..< 12:
      gMsg.txId[k] = uint8((r1 shr uint64((k mod 8) * 8)) xor uint64(idx * 7 + k))

    let kind = idx mod 4
    if kind == 0:
      gMsg.msgType = MsgBindingRequest
      let uLen = copyAscii(scratch, "glorp-client:turn01")
      discard addAttr(gMsg, AttrUsername, scratch, uLen)
      let sLen = copyAscii(scratch, "glorp-nat-probe")
      discard addAttr(gMsg, AttrSoftware, scratch, sLen)
    elif kind == 1:
      gMsg.msgType = MsgBindingSuccess
      var a4 = StunAddr(family: FamilyIPv4, port: uint16(1024 + (r2 mod 64000'u64)))
      a4.ip[0] = uint8(192 + (r2 and 3'u64))
      a4.ip[1] = uint8((r2 shr 8) and 0xFF'u64)
      a4.ip[2] = uint8((r2 shr 16) and 0xFF'u64)
      a4.ip[3] = uint8(1 + ((r2 shr 24) and 254'u64))
      discard addXorMappedAttr(gMsg, a4)
      let rLen = copyAscii(scratch, "stun.glorp.net")
      discard addAttr(gMsg, AttrRealm, scratch, rLen)
    elif kind == 2:
      gMsg.msgType = MsgBindingSuccess
      var a6 = StunAddr(family: FamilyIPv6, port: uint16(3478 + (r2 mod 30000'u64)))
      for b in 0 ..< 8:
        a6.ip[b] = uint8((r1 shr uint64(b * 8)) and 0xFF'u64)
        a6.ip[8 + b] = uint8((r2 shr uint64(b * 8)) and 0xFF'u64)
      discard addXorMappedAttr(gMsg, a6)
      let nLen = copyAscii(scratch, "nonce-991a8b")
      discard addAttr(gMsg, AttrNonce, scratch, nLen)
    else:
      gMsg.msgType = MsgBindingError
      let reasonLen = copyAscii(scratch, "Stale Nonce")
      discard addErrorCodeAttr(gMsg, 438'u16, scratch, reasonLen)
      var unk: array[4, uint8]
      unk[0] = 0x80; unk[1] = 0x50; unk[2] = 0x80; unk[3] = 0x54
      discard addAttr(gMsg, AttrUnknownAttributes, unk, 4)

    let useIntegrity = (idx mod 5) != 4
    let wLen = encodeStunMessage(gMsg, useIntegrity, keyBuf, keyLen, true, gWire, gWire.len)
    if wLen <= StunHeaderSize:
      return 0xDEAD0002'u64

    # Corrupt 1 message in 16 to exercise tamper detection
    if (idx and 15) == 15:
      gWire[wLen - 1] = gWire[wLen - 1] xor 0x55'u8

    if not decodeStunMessage(gWire, wLen, keyBuf, keyLen, gDecoded):
      return 0xDEAD0003'u64

    for b in 0 ..< wLen:
      hash = (hash xor uint64(gWire[b])) * 1099511628211'u64
    hash = fnv1aU64(hash, uint64(gDecoded.msgType))
    hash = fnv1aU64(hash, uint64(gDecoded.attrCount))
    hash = fnv1aU64(hash, uint64(gDecoded.fingerprintCrc))
    hash = fnv1aU64(hash, (if gDecoded.fingerprintOk: 1'u64 else: 0'u64) or
                          (if gDecoded.integrityOk: 2'u64 else: 0'u64))
    if gDecoded.hasXorMapped:
      hash = fnv1aU64(hash, uint64(gDecoded.xorMapped.port))
      for k in 0 ..< 16:
        hash = (hash xor uint64(gDecoded.xorMapped.ip[k])) * 1099511628211'u64
    if gDecoded.hasErrorCode:
      hash = fnv1aU64(hash, uint64(gDecoded.errorCode))

  hash
