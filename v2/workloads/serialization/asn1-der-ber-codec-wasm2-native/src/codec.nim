{.push checks: off.}

# ITU-T X.690 ASN.1 BER/DER TLV Encoder, Strict Canonical DER Validator,
# Permissive BER Decoder, and BER-to-DER Canonicalizer.

import arena, oid_time

# ---- Tag & Length Header Encoding ----

proc writeTag*(dst: var array[12, uint8], tagClass: uint8, constructed: uint8, tagNum: uint32): int32 =
  let prefix = uint8(((tagClass and 3'u8) shl 6) or ((constructed and 1'u8) shl 5))
  if tagNum < 31'u32:
    dst[0] = prefix or uint8(tagNum)
    return 1
  dst[0] = prefix or 0x1f'u8
  var tmp: array[8, uint8]
  var n = tagNum
  var k = 0'i32
  tmp[0] = uint8(n and 0x7f'u32)
  n = n shr 7
  k = 1
  while n > 0'u32:
    tmp[k] = uint8((n and 0x7f'u32) or 0x80'u32)
    n = n shr 7
    k += 1
  var outPos = 1'i32
  for i in countdown(k - 1, 0):
    dst[outPos] = tmp[i]
    outPos += 1
  outPos

proc writeDerLength*(dst: var array[12, uint8], off: int32, length: int32): int32 =
  if length < 128:
    dst[off] = uint8(length)
    return 1
  elif length <= 0xff:
    dst[off] = 0x81'u8
    dst[off + 1] = uint8(length)
    return 2
  elif length <= 0xffff:
    dst[off] = 0x82'u8
    dst[off + 1] = uint8((length shr 8) and 0xff)
    dst[off + 2] = uint8(length and 0xff)
    return 3
  elif length <= 0xffffff:
    dst[off] = 0x83'u8
    dst[off + 1] = uint8((length shr 16) and 0xff)
    dst[off + 2] = uint8((length shr 8) and 0xff)
    dst[off + 3] = uint8(length and 0xff)
    return 4
  else:
    dst[off] = 0x84'u8
    dst[off + 1] = uint8((length shr 24) and 0xff)
    dst[off + 2] = uint8((length shr 16) and 0xff)
    dst[off + 3] = uint8((length shr 8) and 0xff)
    dst[off + 4] = uint8(length and 0xff)
    return 5

proc writeHeader*(enc: var TlvEncoder, tagClass: uint8, constructed: uint8, tagNum: uint32, valLen: int32) =
  if enc.err != ErrOk: return
  var hdr: array[12, uint8]
  let tLen = writeTag(hdr, tagClass, constructed, tagNum)
  let lLen = writeDerLength(hdr, tLen, valLen)
  if not enc.buf.pushSlice(hdr, 0, tLen + lLen):
    enc.err = ErrArenaFull

# ---- Primitive DER Encoders ----

proc encodeNull*(enc: var TlvEncoder) =
  enc.writeHeader(ClassUniversal, 0'u8, TagNull, 0)

proc encodeBoolean*(enc: var TlvEncoder, val: bool) =
  enc.writeHeader(ClassUniversal, 0'u8, TagBoolean, 1)
  if not enc.buf.pushByte(if val: 0xff'u8 else: 0x00'u8):
    enc.err = ErrArenaFull

proc encodeInt64*(enc: var TlvEncoder, val: int64) =
  var tmp: array[9, uint8]
  var u = cast[uint64](val)
  for i in countdown(7, 0):
    tmp[i] = uint8(u and 0xff'u64)
    u = u shr 8
  # Strip redundant leading 0x00 or 0xFF octets per X.690 §8.3.2
  var start = 0'i32
  if val >= 0:
    while start < 7 and tmp[start] == 0x00'u8 and (tmp[start + 1] and 0x80'u8) == 0'u8:
      start += 1
  else:
    while start < 7 and tmp[start] == 0xff'u8 and (tmp[start + 1] and 0x80'u8) != 0'u8:
      start += 1
  let n = 8 - start
  enc.writeHeader(ClassUniversal, 0'u8, TagInteger, n)
  if not enc.buf.pushSlice(tmp, start, n):
    enc.err = ErrArenaFull

proc encodeBigUint*(enc: var TlvEncoder, mag: openArray[uint8], n: int32) =
  # Encode unsigned big-endian magnitude as positive canonical DER INTEGER
  var start = 0'i32
  while start < n - 1 and mag[start] == 0'u8:
    start += 1
  let effLen = n - start
  let needZero = (mag[start] and 0x80'u8) != 0'u8
  enc.writeHeader(ClassUniversal, 0'u8, TagInteger, effLen + (if needZero: 1 else: 0))
  if needZero:
    if not enc.buf.pushByte(0'u8):
      enc.err = ErrArenaFull
      return
  if not enc.buf.pushSlice(mag, start, effLen):
    enc.err = ErrArenaFull

proc encodeOid*(enc: var TlvEncoder, oid: OidValue) =
  var raw: array[128, uint8]
  var n = 0'i32
  let rc = encodeOidBytes(oid, raw, n)
  if rc != ErrOk:
    enc.err = rc
    return
  enc.writeHeader(ClassUniversal, 0'u8, TagOid, n)
  if not enc.buf.pushSlice(raw, 0, n):
    enc.err = ErrArenaFull

proc encodeOctetString*(enc: var TlvEncoder, data: openArray[uint8], off, n: int32) =
  enc.writeHeader(ClassUniversal, 0'u8, TagOctetString, n)
  if not enc.buf.pushSlice(data, off, n):
    enc.err = ErrArenaFull

proc encodeTaggedPrimitive*(enc: var TlvEncoder, tagClass: uint8, tagNum: uint32, data: openArray[uint8], off, n: int32) =
  enc.writeHeader(tagClass, 0'u8, tagNum, n)
  if not enc.buf.pushSlice(data, off, n):
    enc.err = ErrArenaFull

proc encodeBitString*(enc: var TlvEncoder, bits: openArray[uint8], off, n: int32, unusedBits: uint8) =
  if unusedBits > 7'u8 or (n == 0 and unusedBits != 0'u8):
    enc.err = ErrBadBitString
    return
  enc.writeHeader(ClassUniversal, 0'u8, TagBitString, n + 1)
  if not enc.buf.pushByte(unusedBits):
    enc.err = ErrArenaFull
    return
  if n > 0:
    if not enc.buf.pushSlice(bits, off, n - 1):
      enc.err = ErrArenaFull
      return
    # Clear trailing unused bits per DER X.690 §11.2.1
    let mask = uint8(not ((1'u32 shl unusedBits) - 1'u32))
    if not enc.buf.pushByte(bits[off + n - 1] and mask):
      enc.err = ErrArenaFull

proc encodeStringTag*(enc: var TlvEncoder, tagNum: uint32, s: cstring) =
  let n = int32(s.len)
  enc.writeHeader(ClassUniversal, 0'u8, tagNum, n)
  for i in 0 ..< n:
    if not enc.buf.pushByte(uint8(s[i])):
      enc.err = ErrArenaFull
      return

proc encodeTime*(enc: var TlvEncoder, t: Asn1Time) =
  var raw: array[20, uint8]
  var n = 0'i32
  formatTimeBytes(t, raw, n)
  let tag = if t.isGeneralized: TagGeneralizedTime else: TagUtcTime
  enc.writeHeader(ClassUniversal, 0'u8, tag, n)
  if not enc.buf.pushSlice(raw, 0, n):
    enc.err = ErrArenaFull

# ---- Constructed-TLV Stack (with length-shift backpatch & DER SET OF sorting) ----

proc beginConstructed*(enc: var TlvEncoder, tagClass: uint8, tagNum: uint32, isSetOf: bool = false) =
  if enc.err != ErrOk: return
  if enc.sp >= MaxStackDepth:
    enc.err = ErrDepthExceeded
    return
  enc.frames[enc.sp].tagClass = tagClass
  enc.frames[enc.sp].constructed = 1'u8
  enc.frames[enc.sp].tagNum = tagNum
  enc.frames[enc.sp].contentStart = enc.buf.len
  enc.frames[enc.sp].isSetOf = isSetOf
  enc.sp += 1

proc beginSequence*(enc: var TlvEncoder) {.inline.} =
  enc.beginConstructed(ClassUniversal, TagSequence, false)

proc beginSet*(enc: var TlvEncoder) {.inline.} =
  enc.beginConstructed(ClassUniversal, TagSet, true)

proc beginContextExplicit*(enc: var TlvEncoder, tagNum: uint32) {.inline.} =
  enc.beginConstructed(ClassContext, tagNum, false)

# Helper: measure one complete DER TLV starting at buf[pos..endPos)
proc measureTlvSpan(buf: openArray[uint8], pos, endPos: int32): int32 =
  if pos >= endPos: return -1
  var p = pos
  let b0 = buf[p]
  p += 1
  if (b0 and 0x1f'u8) == 0x1f'u8:
    while p < endPos and (buf[p] and 0x80'u8) != 0'u8: p += 1
    p += 1
  if p >= endPos: return -1
  let lb = buf[p]
  p += 1
  var valLen = 0'i32
  if (lb and 0x80'u8) == 0'u8:
    valLen = int32(lb)
  else:
    let cnt = int32(lb and 0x7f'u8)
    if cnt == 0 or cnt > 4 or p + cnt > endPos: return -1
    for i in 0 ..< cnt:
      valLen = (valLen shl 8) or int32(buf[p + i])
    p += cnt
  if p + valLen > endPos: return -1
  (p + valLen) - pos

# Sort encoded DER elements inside buf[start..endPos) in canonical X.690 §11.6 lexicographic order
var setSortScratch: array[MaxBufBytes, uint8]

proc sortDerSetElements(buf: var ByteBuf, start, endPos: int32) =
  var offs: array[MaxSetElems, int32]
  var lens: array[MaxSetElems, int32]
  var count = 0'i32
  var p = start
  while p < endPos and count < MaxSetElems:
    let span = measureTlvSpan(buf.data, p, endPos)
    if span <= 0: return
    offs[count] = p
    lens[count] = span
    count += 1
    p += span
  if count <= 1 or p != endPos: return

  # Insertion sort element descriptors by lexicographical octet comparison
  for i in 1 ..< count:
    let kOff = offs[i]
    let kLen = lens[i]
    var j = i - 1
    while j >= 0 and compareLex(buf.data, offs[j], lens[j], kOff, kLen) > 0:
      offs[j + 1] = offs[j]
      lens[j + 1] = lens[j]
      j -= 1
    offs[j + 1] = kOff
    lens[j + 1] = kLen

  # Copy sorted elements into scratch and back
  let total = endPos - start
  var wp = 0'i32
  for i in 0 ..< count:
    let o = offs[i]
    let l = lens[i]
    for b in 0 ..< l:
      setSortScratch[wp + b] = buf.data[o + b]
    wp += l
  for b in 0 ..< total:
    buf.data[start + b] = setSortScratch[b]

proc endConstructed*(enc: var TlvEncoder) =
  if enc.err != ErrOk: return
  if enc.sp <= 0:
    enc.err = ErrBadConstructed
    return
  enc.sp -= 1
  let f = enc.frames[enc.sp]
  let contentStart = f.contentStart
  let contentEnd = enc.buf.len
  let contentLen = contentEnd - contentStart

  if f.isSetOf and contentLen > 0:
    sortDerSetElements(enc.buf, contentStart, contentEnd)

  var hdr: array[12, uint8]
  let tLen = writeTag(hdr, f.tagClass, f.constructed, f.tagNum)
  let lLen = writeDerLength(hdr, tLen, contentLen)
  let hdrLen = tLen + lLen
  if enc.buf.len + hdrLen > MaxBufBytes:
    enc.err = ErrArenaFull
    return

  # Shift content right by hdrLen to insert exact minimal TLV header
  for i in countdown(contentLen - 1, 0):
    enc.buf.data[contentStart + hdrLen + i] = enc.buf.data[contentStart + i]
  for i in 0 ..< hdrLen:
    enc.buf.data[contentStart + i] = hdr[i]
  enc.buf.len += hdrLen

# ---- Strict DER & Permissive BER Recursive Decoder ----

proc decodeTlvRec(
  src: openArray[uint8],
  pos: var int32,
  limit: int32,
  arena: var TlvArena,
  parent: int32,
  depth: int32,
  strictDer: bool,
  outNodeId: var int32
): int32 =
  if depth > MaxStackDepth: return ErrDepthExceeded
  if pos >= limit: return ErrTruncated

  let tlvStart = pos
  let b0 = src[pos]
  pos += 1
  let tagClass = (b0 shr 6) and 3'u8
  let constructed = (b0 shr 5) and 1'u8
  var tagNum = uint32(b0 and 0x1f'u8)
  var nodeFlags = 0'u16

  if tagNum == 0x1f'u32:
    # High-tag-number form (X.690 §8.1.2.4)
    nodeFlags = nodeFlags or FlagHighTag
    if pos >= limit: return ErrTruncated
    if src[pos] == 0x80'u8:
      return ErrNonMinimalTag
    tagNum = 0'u32
    var bytesRead = 0
    while true:
      if pos >= limit: return ErrTruncated
      let tb = src[pos]
      pos += 1
      bytesRead += 1
      if bytesRead > 5: return ErrTagOverflow
      tagNum = (tagNum shl 7) or uint32(tb and 0x7f'u8)
      if (tb and 0x80'u8) == 0'u8: break
    if tagNum < 31'u32:
      return ErrNonMinimalTag

  if pos >= limit: return ErrTruncated
  let lb = src[pos]
  pos += 1
  var isIndef = false
  var valLen = 0'i32

  if lb == 0x80'u8:
    # Indefinite length
    if strictDer: return ErrIndefiniteInDer
    if constructed == 0'u8: return ErrPrimitiveIndefinite
    isIndef = true
    nodeFlags = nodeFlags or FlagIndefinite
  elif (lb and 0x80'u8) == 0'u8:
    valLen = int32(lb)
  else:
    let lenBytes = int32(lb and 0x7f'u8)
    nodeFlags = nodeFlags or FlagLongLen
    if lenBytes == 0x7f: return ErrLengthOverflow
    if lenBytes > 4: return ErrLengthOverflow
    if pos + lenBytes > limit: return ErrTruncated
    if strictDer and src[pos] == 0x00'u8:
      return ErrNonMinimalLength
    for i in 0 ..< lenBytes:
      valLen = (valLen shl 8) or int32(src[pos + i])
    pos += lenBytes
    if strictDer and valLen < 128:
      return ErrNonMinimalLength
    if valLen < 0 or pos + valLen > limit:
      return ErrTruncated

  let valStart = pos
  let nodeId = arena.allocNode(parent, depth)
  if nodeId < 0: return ErrArenaFull
  arena.nodes[nodeId].tagClass = tagClass
  arena.nodes[nodeId].constructed = constructed
  arena.nodes[nodeId].flags = nodeFlags
  arena.nodes[nodeId].tagNum = tagNum
  arena.nodes[nodeId].tlvOff = tlvStart
  arena.nodes[nodeId].valOff = valStart

  # Enforce universal primitive/constructed constraints in DER
  if strictDer and tagClass == ClassUniversal:
    case tagNum
    of TagBoolean, TagInteger, TagBitString, TagOctetString, TagNull, TagOid,
       TagUtf8String, TagPrintableString, TagIa5String, TagUtcTime, TagGeneralizedTime:
      if constructed != 0'u8: return ErrBadConstructed
    of TagSequence, TagSet:
      if constructed == 0'u8: return ErrBadConstructed
    else: discard

  if constructed != 0'u8:
    if isIndef:
      var foundEoc = false
      while pos < limit:
        if pos + 1 < limit and src[pos] == 0x00'u8 and src[pos + 1] == 0x00'u8:
          arena.nodes[nodeId].valLen = pos - valStart
          pos += 2
          foundEoc = true
          break
        var childId = -1'i32
        let rc = decodeTlvRec(src, pos, limit, arena, nodeId, depth + 1, strictDer, childId)
        if rc != ErrOk: return rc
      if not foundEoc: return ErrMissingEoc
      arena.nodes[nodeId].tlvLen = pos - tlvStart
    else:
      let subEnd = valStart + valLen
      arena.nodes[nodeId].valLen = valLen
      var prevChildOff = -1'i32
      var prevChildLen = 0'i32
      let checkSetOrder = strictDer and tagClass == ClassUniversal and tagNum == TagSet
      while pos < subEnd:
        var childId = -1'i32
        let rc = decodeTlvRec(src, pos, subEnd, arena, nodeId, depth + 1, strictDer, childId)
        if rc != ErrOk: return rc
        if checkSetOrder:
          let cOff = arena.nodes[childId].tlvOff
          let cLen = arena.nodes[childId].tlvLen
          if prevChildOff >= 0:
            if compareLex(src, prevChildOff, prevChildLen, cOff, cLen) > 0:
              return ErrUnsortedSet
          prevChildOff = cOff
          prevChildLen = cLen
      if pos != subEnd: return ErrTruncated
      if checkSetOrder:
        arena.nodes[nodeId].flags = arena.nodes[nodeId].flags or FlagSetSorted
      arena.nodes[nodeId].tlvLen = pos - tlvStart
  else:
    # Primitive value
    arena.nodes[nodeId].valLen = valLen
    pos = valStart + valLen
    arena.nodes[nodeId].tlvLen = pos - tlvStart

    # Validate universal primitive payloads
    if tagClass == ClassUniversal:
      case tagNum
      of TagNull:
        if valLen != 0: return ErrBadNullLength
      of TagBoolean:
        let rc = validateDerBoolean(src, valStart, valLen, strictDer)
        if rc != ErrOk: return rc
      of TagInteger:
        let rc = validateDerInteger(src, valStart, valLen, strictDer)
        if rc != ErrOk: return rc
      of TagBitString:
        let rc = validateDerBitString(src, valStart, valLen, strictDer)
        if rc != ErrOk: return rc
      of TagOid:
        var tmpOid: OidValue
        let rc = decodeOidBytes(src, valStart, valLen, tmpOid, strictDer)
        if rc != ErrOk: return rc
      of TagUtcTime:
        var tmpT: Asn1Time
        let rc = validateUtcTime(src, valStart, valLen, tmpT, strictDer)
        if rc != ErrOk: return rc
      of TagGeneralizedTime:
        var tmpT: Asn1Time
        let rc = validateGeneralizedTime(src, valStart, valLen, tmpT, strictDer)
        if rc != ErrOk: return rc
      of TagPrintableString:
        if strictDer:
          let rc = validatePrintableString(src, valStart, valLen)
          if rc != ErrOk: return rc
      of TagIa5String:
        if strictDer:
          let rc = validateIa5String(src, valStart, valLen)
          if rc != ErrOk: return rc
      of TagUtf8String:
        if strictDer:
          let rc = validateUtf8String(src, valStart, valLen)
          if rc != ErrOk: return rc
      else: discard

  outNodeId = nodeId
  ErrOk

proc decodeAsn1*(src: openArray[uint8], n: int32, arena: var TlvArena, strictDer: bool): int32 =
  arena.reset()
  var pos = 0'i32
  var rootId = -1'i32
  let rc = decodeTlvRec(src, pos, n, arena, -1, 0, strictDer, rootId)
  if rc != ErrOk: return rc
  if pos != n: return ErrTrailingBytes
  ErrOk

# ---- BER-to-DER Canonicalizer ----
# Walks a decoded BER arena and emits strictly canonical DER:
# - Definite minimal lengths (resolves indefinite 0x80..0x00 0x00)
# - Flattens constructed BER OCTET STRINGs into single primitive DER OCTET STRING
# - Normalizes BOOLEAN non-zero to 0xFF
# - Strips non-minimal leading 0x00/0xFF from INTEGER
# - Zeroes dirty unused trailing bits in BIT STRING
# - Lexicographically sorts SET / SET OF elements per X.690 §11.6

var flatScratch: array[4096, uint8]

proc flattenConstructedOctets(src: openArray[uint8], arena: var TlvArena, nodeId: int32, outLen: var int32): int32 =
  var child = arena.nodes[nodeId].firstChild
  while child >= 0:
    let cn = arena.nodes[child]
    if cn.constructed != 0'u8:
      let rc = flattenConstructedOctets(src, arena, child, outLen)
      if rc != ErrOk: return rc
    else:
      if outLen + cn.valLen > 4096: return ErrArenaFull
      for i in 0 ..< cn.valLen:
        flatScratch[outLen + i] = src[cn.valOff + i]
      outLen += cn.valLen
    child = cn.nextSib
  ErrOk

proc canonicalizeNode(src: openArray[uint8], arena: var TlvArena, nodeId: int32, enc: var TlvEncoder) =
  if enc.err != ErrOk: return
  let n = arena.nodes[nodeId]

  # Constructed BER OCTET STRING -> flattened primitive DER OCTET STRING
  if n.tagClass == ClassUniversal and n.tagNum == TagOctetString and n.constructed != 0'u8:
    var flatLen = 0'i32
    let rc = flattenConstructedOctets(src, arena, nodeId, flatLen)
    if rc != ErrOk:
      enc.err = rc
      return
    enc.encodeOctetString(flatScratch, 0, flatLen)
    return

  if n.constructed != 0'u8:
    let isSet = (n.tagClass == ClassUniversal and n.tagNum == TagSet)
    enc.beginConstructed(n.tagClass, n.tagNum, isSet)
    var child = n.firstChild
    while child >= 0:
      canonicalizeNode(src, arena, child, enc)
      child = arena.nodes[child].nextSib
    enc.endConstructed()
    return

  # Primitive canonicalization
  if n.tagClass == ClassUniversal and n.tagNum == TagBoolean and n.valLen == 1:
    enc.encodeBoolean(src[n.valOff] != 0'u8)
  elif n.tagClass == ClassUniversal and n.tagNum == TagInteger and n.valLen >= 1:
    var st = n.valOff
    let en = n.valOff + n.valLen
    while st + 1 < en:
      if src[st] == 0x00'u8 and (src[st + 1] and 0x80'u8) == 0'u8:
        st += 1
      elif src[st] == 0xff'u8 and (src[st + 1] and 0x80'u8) != 0'u8:
        st += 1
      else:
        break
    enc.encodeTaggedPrimitive(ClassUniversal, TagInteger, src, st, en - st)
  elif n.tagClass == ClassUniversal and n.tagNum == TagBitString and n.valLen >= 1:
    let unused = src[n.valOff]
    enc.encodeBitString(src, n.valOff + 1, n.valLen - 1, unused)
  else:
    enc.encodeTaggedPrimitive(n.tagClass, n.tagNum, src, n.valOff, n.valLen)

proc canonicalizeBerToDer*(src: openArray[uint8], n: int32, tmpArena: var TlvArena, outEnc: var TlvEncoder): int32 =
  let rc = decodeAsn1(src, n, tmpArena, strictDer = false)
  if rc != ErrOk: return rc
  outEnc.reset()
  canonicalizeNode(src, tmpArena, 0, outEnc)
  outEnc.err
