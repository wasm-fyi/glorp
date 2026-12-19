{.push checks: off.}

import stun_types, crypto_crc

proc encodeXorMappedValue*(addrIn: StunAddr; txId: array[12, uint8]; outVal: var array[MaxAttrValueBytes, uint8]): uint16 =
  outVal[0] = 0'u8
  outVal[1] = addrIn.family
  let xPort = addrIn.port xor uint16(StunMagicCookie shr 16)
  outVal[2] = uint8((xPort shr 8) and 0xFF'u16)
  outVal[3] = uint8(xPort and 0xFF'u16)

  var cookieBytes: array[4, uint8]
  cookieBytes[0] = uint8((StunMagicCookie shr 24) and 0xFF'u32)
  cookieBytes[1] = uint8((StunMagicCookie shr 16) and 0xFF'u32)
  cookieBytes[2] = uint8((StunMagicCookie shr 8) and 0xFF'u32)
  cookieBytes[3] = uint8(StunMagicCookie and 0xFF'u32)

  if addrIn.family == FamilyIPv4:
    for i in 0 ..< 4:
      outVal[4 + i] = addrIn.ip[i] xor cookieBytes[i]
    return 8'u16
  elif addrIn.family == FamilyIPv6:
    for i in 0 ..< 4:
      outVal[4 + i] = addrIn.ip[i] xor cookieBytes[i]
    for i in 0 ..< 12:
      outVal[8 + i] = addrIn.ip[4 + i] xor txId[i]
    return 20'u16
  return 0'u16

proc decodeXorMappedValue*(val: openArray[uint8]; valLen: int; txId: array[12, uint8]; outAddr: var StunAddr): bool =
  if valLen < 8:
    return false
  let fam = val[1]
  let xPort = (uint16(val[2]) shl 8) or uint16(val[3])
  outAddr.family = fam
  outAddr.port = xPort xor uint16(StunMagicCookie shr 16)

  var cookieBytes: array[4, uint8]
  cookieBytes[0] = uint8((StunMagicCookie shr 24) and 0xFF'u32)
  cookieBytes[1] = uint8((StunMagicCookie shr 16) and 0xFF'u32)
  cookieBytes[2] = uint8((StunMagicCookie shr 8) and 0xFF'u32)
  cookieBytes[3] = uint8(StunMagicCookie and 0xFF'u32)

  if fam == FamilyIPv4 and valLen >= 8:
    for i in 0 ..< 4:
      outAddr.ip[i] = val[4 + i] xor cookieBytes[i]
    return true
  elif fam == FamilyIPv6 and valLen >= 20:
    for i in 0 ..< 4:
      outAddr.ip[i] = val[4 + i] xor cookieBytes[i]
    for i in 0 ..< 12:
      outAddr.ip[4 + i] = val[8 + i] xor txId[i]
    return true
  return false

proc addAttr*(msg: var StunMessage; attrType: uint16; data: openArray[uint8]; dataLen: int): bool =
  if msg.attrCount >= MaxStunAttrs or dataLen > MaxAttrValueBytes:
    return false
  var a: StunAttr
  a.attrType = attrType
  a.length = uint16(dataLen)
  for i in 0 ..< dataLen:
    a.value[i] = data[i]
  msg.attrs[msg.attrCount] = a
  msg.attrCount += 1
  true

proc addXorMappedAttr*(msg: var StunMessage; addrIn: StunAddr): bool =
  if msg.attrCount >= MaxStunAttrs:
    return false
  var buf: array[MaxAttrValueBytes, uint8]
  let n = encodeXorMappedValue(addrIn, msg.txId, buf)
  if n == 0'u16:
    return false
  addAttr(msg, AttrXorMappedAddress, buf, int(n))

proc addErrorCodeAttr*(msg: var StunMessage; code: uint16; reason: openArray[uint8]; reasonLen: int): bool =
  if 4 + reasonLen > MaxAttrValueBytes:
    return false
  var buf: array[MaxAttrValueBytes, uint8]
  buf[0] = 0'u8
  buf[1] = 0'u8
  buf[2] = uint8((code div 100'u16) and 0x07'u16)
  buf[3] = uint8(code mod 100'u16)
  for i in 0 ..< reasonLen:
    buf[4 + i] = reason[i]
  addAttr(msg, AttrErrorCode, buf, 4 + reasonLen)

proc encodeStunMessage*(msg: StunMessage;
                        withIntegrity: bool;
                        integrityKey: openArray[uint8];
                        keyLen: int;
                        withFingerprint: bool;
                        outBuf: var openArray[uint8];
                        maxOut: int): int =
  if maxOut < StunHeaderSize:
    return 0

  writeBe16(outBuf, 0, msg.msgType and 0x3FFF'u16)
  writeBe16(outBuf, 2, 0'u16) # filled dynamically
  writeBe32(outBuf, 4, StunMagicCookie)
  for i in 0 ..< 12:
    outBuf[8 + i] = msg.txId[i]

  var off = StunHeaderSize
  for idx in 0 ..< msg.attrCount:
    let a = msg.attrs[idx]
    if a.attrType == AttrMessageIntegrity or a.attrType == AttrFingerprint:
      continue
    let padded = (int(a.length) + 3) and (not 3)
    if off + 4 + padded > maxOut:
      return 0
    writeBe16(outBuf, off, a.attrType)
    writeBe16(outBuf, off + 2, a.length)
    for i in 0 ..< int(a.length):
      outBuf[off + 4 + i] = a.value[i]
    for i in int(a.length) ..< padded:
      outBuf[off + 4 + i] = 0'u8
    off += 4 + padded

  if withIntegrity:
    if off + 24 > maxOut:
      return 0
    # RFC 8489 Section 14.4: length field includes MESSAGE-INTEGRITY (24 bytes) before HMAC
    let lenForHmac = uint16((off - StunHeaderSize) + 24)
    writeBe16(outBuf, 2, lenForHmac)
    var mac: array[20, uint8]
    hmacSha1(integrityKey, keyLen, outBuf, off, mac)
    writeBe16(outBuf, off, AttrMessageIntegrity)
    writeBe16(outBuf, off + 2, 20'u16)
    for i in 0 ..< 20:
      outBuf[off + 4 + i] = mac[i]
    off += 24

  if withFingerprint:
    if off + 8 > maxOut:
      return 0
    # RFC 8489 Section 14.7: length field includes FINGERPRINT (8 bytes) before CRC-32
    let lenForCrc = uint16((off - StunHeaderSize) + 8)
    writeBe16(outBuf, 2, lenForCrc)
    let crc = crc32Ieee(outBuf, off) xor StunFingerprintXor
    writeBe16(outBuf, off, AttrFingerprint)
    writeBe16(outBuf, off + 2, 4'u16)
    writeBe32(outBuf, off + 4, crc)
    off += 8
  else:
    writeBe16(outBuf, 2, uint16(off - StunHeaderSize))

  off

proc decodeStunMessage*(buf: openArray[uint8];
                        bufLen: int;
                        integrityKey: openArray[uint8];
                        keyLen: int;
                        outMsg: var StunMessage): bool =
  if bufLen < StunHeaderSize:
    return false
  # Top two bits MUST be 00 per RFC 8489 Section 5
  if (buf[0] and 0xC0'u8) != 0'u8:
    return false

  let msgType = readBe16(buf, 0)
  let msgLen = readBe16(buf, 2)
  if (msgLen and 3'u16) != 0'u16:
    return false
  if StunHeaderSize + int(msgLen) > bufLen:
    return false

  let cookie = readBe32(buf, 4)
  if cookie != StunMagicCookie:
    return false

  outMsg = StunMessage(msgType: msgType, msgLen: msgLen, cookie: cookie)
  for i in 0 ..< 12:
    outMsg.txId[i] = buf[8 + i]

  let endOff = StunHeaderSize + int(msgLen)
  var off = StunHeaderSize
  while off + 4 <= endOff:
    let aType = readBe16(buf, off)
    let aLen = readBe16(buf, off + 2)
    let padded = (int(aLen) + 3) and (not 3)
    if off + 4 + padded > endOff:
      return false

    if aType == AttrFingerprint and aLen == 4'u16:
      outMsg.hasFingerprint = true
      let gotCrc = readBe32(buf, off + 4)
      outMsg.fingerprintCrc = gotCrc
      # Verify CRC-32 up to FINGERPRINT (header length already includes FINGERPRINT)
      let calcCrc = crc32Ieee(buf, off) xor StunFingerprintXor
      outMsg.fingerprintOk = (gotCrc == calcCrc)
    elif aType == AttrMessageIntegrity and aLen == 20'u16:
      outMsg.hasIntegrity = true
      if keyLen > 0 and off >= StunHeaderSize:
        # Temporarily construct header with length up to and including MESSAGE-INTEGRITY
        var tmpMsg: array[640, uint8]
        let copyLen = if off > 576: 576 else: off
        for i in 0 ..< copyLen:
          tmpMsg[i] = buf[i]
        let lenForHmac = uint16((off - StunHeaderSize) + 24)
        writeBe16(tmpMsg, 2, lenForHmac)
        var mac: array[20, uint8]
        hmacSha1(integrityKey, keyLen, tmpMsg, copyLen, mac)
        var match = true
        for i in 0 ..< 20:
          if mac[i] != buf[off + 4 + i]:
            match = false
        outMsg.integrityOk = match

    if aType == AttrXorMappedAddress:
      var addrVal: array[MaxAttrValueBytes, uint8]
      let cp = if int(aLen) > MaxAttrValueBytes: MaxAttrValueBytes else: int(aLen)
      for i in 0 ..< cp:
        addrVal[i] = buf[off + 4 + i]
      if decodeXorMappedValue(addrVal, cp, outMsg.txId, outMsg.xorMapped):
        outMsg.hasXorMapped = true
    elif aType == AttrMappedAddress and int(aLen) >= 8:
      outMsg.hasMapped = true
      outMsg.mapped.family = buf[off + 5]
      outMsg.mapped.port = readBe16(buf, off + 6)
      if outMsg.mapped.family == FamilyIPv4:
        for i in 0 ..< 4:
          outMsg.mapped.ip[i] = buf[off + 8 + i]
    elif aType == AttrErrorCode and int(aLen) >= 4:
      outMsg.hasErrorCode = true
      let cls = uint16(buf[off + 6] and 0x07'u8)
      let num = uint16(buf[off + 7])
      outMsg.errorCode = cls * 100'u16 + num

    if outMsg.attrCount < MaxStunAttrs and int(aLen) <= MaxAttrValueBytes:
      var attr: StunAttr
      attr.attrType = aType
      attr.length = aLen
      for i in 0 ..< int(aLen):
        attr.value[i] = buf[off + 4 + i]
      outMsg.attrs[outMsg.attrCount] = attr
      outMsg.attrCount += 1

    off += 4 + padded

  off == endOff
