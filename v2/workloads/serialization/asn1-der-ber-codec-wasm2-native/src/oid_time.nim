{.push checks: off.}

# ASN.1 Primitive Codecs & Strict ITU-T X.690 DER Validators:
# - OBJECT IDENTIFIER (base-40 first byte + base-128 VLQ arcs)
# - UTCTime & GeneralizedTime (full Gregorian calendar + leap-year + UTC 'Z' checks)
# - INTEGER (minimal two's-complement big-endian)
# - BOOLEAN (strict 0x00 / 0xFF in DER)
# - BIT STRING (unused-bits count 0..7 + zero trailing pad bits in DER)
# - PrintableString / IA5String / UTF8String character-set validation

import arena

type
  OidValue* = object
    arcs*: array[MaxOidArcs, uint64]
    count*: int32

  Asn1Time* = object
    year*: int32
    month*: int32
    day*: int32
    hour*: int32
    minute*: int32
    second*: int32
    isGeneralized*: bool

proc encodeOidBytes*(oid: OidValue, dst: var array[128, uint8], outLen: var int32): int32 =
  if oid.count < 2: return ErrBadOid
  let a0 = oid.arcs[0]
  let a1 = oid.arcs[1]
  if a0 > 2'u64: return ErrBadOid
  if a0 < 2'u64 and a1 >= 40'u64: return ErrBadOid

  outLen = 0
  # Base-40 packing of first two arcs (encoded as base-128 VLQ if >= 128 when a0 == 2)
  var firstCombined = a0 * 40'u64 + a1
  var tmp: array[10, uint8]
  var k = 0
  tmp[0] = uint8(firstCombined and 0x7f'u64)
  firstCombined = firstCombined shr 7
  k = 1
  while firstCombined > 0'u64:
    tmp[k] = uint8((firstCombined and 0x7f'u64) or 0x80'u64)
    firstCombined = firstCombined shr 7
    k += 1
  for i in countdown(k - 1, 0):
    if outLen >= 128: return ErrBadOid
    dst[outLen] = tmp[i]
    outLen += 1

  # Subsequent arcs in minimal base-128 VLQ
  for idx in 2 ..< oid.count:
    var v = oid.arcs[idx]
    k = 0
    tmp[0] = uint8(v and 0x7f'u64)
    v = v shr 7
    k = 1
    while v > 0'u64:
      tmp[k] = uint8((v and 0x7f'u64) or 0x80'u64)
      v = v shr 7
      k += 1
    for i in countdown(k - 1, 0):
      if outLen >= 128: return ErrBadOid
      dst[outLen] = tmp[i]
      outLen += 1

  ErrOk

proc decodeOidBytes*(src: openArray[uint8], off, n: int32, oid: var OidValue, strictDer: bool): int32 =
  oid.count = 0
  if n <= 0: return ErrBadOid
  var pos = 0
  var arcIdx = 0
  while pos < n:
    let firstByte = src[off + pos]
    # X.690 §8.19.2: subidentifier must be minimally encoded (cannot start with 0x80)
    if firstByte == 0x80'u8:
      return ErrBadOid
    var val = 0'u64
    var bytesRead = 0
    while true:
      if pos >= n: return ErrBadOid
      let b = src[off + pos]
      pos += 1
      bytesRead += 1
      if bytesRead > 9: return ErrBadOid
      val = (val shl 7) or uint64(b and 0x7f'u8)
      if (b and 0x80'u8) == 0'u8:
        break
    if arcIdx == 0:
      if val < 40'u64:
        oid.arcs[0] = 0'u64
        oid.arcs[1] = val
      elif val < 80'u64:
        oid.arcs[0] = 1'u64
        oid.arcs[1] = val - 40'u64
      else:
        oid.arcs[0] = 2'u64
        oid.arcs[1] = val - 80'u64
      arcIdx = 2
    else:
      if arcIdx >= MaxOidArcs: return ErrBadOid
      oid.arcs[arcIdx] = val
      arcIdx += 1
  oid.count = int32(arcIdx)
  if strictDer and oid.count < 2:
    return ErrBadOid
  ErrOk

proc isLeapYear(y: int32): bool {.inline.} =
  ((y mod 4) == 0 and (y mod 100) != 0) or ((y mod 400) == 0)

proc daysInMonth(y, m: int32): int32 =
  case m
  of 1, 3, 5, 7, 8, 10, 12: 31
  of 4, 6, 9, 11: 30
  of 2:
    if isLeapYear(y): 29 else: 28
  else: 0

proc parseTwoDigits(src: openArray[uint8], off: int32, res: var int32): bool {.inline.} =
  let a = src[off]
  let b = src[off + 1]
  if a < uint8('0') or a > uint8('9') or b < uint8('0') or b > uint8('9'):
    return false
  res = int32(a - uint8('0')) * 10 + int32(b - uint8('0'))
  true

proc validateUtcTime*(src: openArray[uint8], off, n: int32, t: var Asn1Time, strictDer: bool): int32 =
  # DER UTCTime MUST be YYMMDDhhmmssZ (exactly 13 bytes)
  if strictDer:
    if n != 13: return ErrBadTime
    if src[off + 12] != uint8('Z'): return ErrBadTime
  else:
    if n < 11: return ErrBadTime
    if src[off + n - 1] != uint8('Z'): return ErrBadTime

  var yy, mo, dd, hh, mi, ss: int32
  if not parseTwoDigits(src, off + 0, yy): return ErrBadTime
  if not parseTwoDigits(src, off + 2, mo): return ErrBadTime
  if not parseTwoDigits(src, off + 4, dd): return ErrBadTime
  if not parseTwoDigits(src, off + 6, hh): return ErrBadTime
  if not parseTwoDigits(src, off + 8, mi): return ErrBadTime
  if n >= 13:
    if not parseTwoDigits(src, off + 10, ss): return ErrBadTime
  else:
    ss = 0

  # RFC 5280 §4.1.2.5.1: YY >= 50 -> 19YY, YY < 50 -> 20YY
  let fullYear = if yy >= 50: 1900 + yy else: 2000 + yy
  if mo < 1 or mo > 12: return ErrBadTime
  if dd < 1 or dd > daysInMonth(fullYear, mo): return ErrBadTime
  if hh < 0 or hh > 23: return ErrBadTime
  if mi < 0 or mi > 59: return ErrBadTime
  if ss < 0 or ss > 59: return ErrBadTime

  t.year = fullYear
  t.month = mo
  t.day = dd
  t.hour = hh
  t.minute = mi
  t.second = ss
  t.isGeneralized = false
  ErrOk

proc validateGeneralizedTime*(src: openArray[uint8], off, n: int32, t: var Asn1Time, strictDer: bool): int32 =
  # DER GeneralizedTime MUST be YYYYMMDDhhmmssZ (15 bytes) or YYYYMMDDhhmmss.fffZ (no trailing 0)
  if n < 15: return ErrBadTime
  if src[off + n - 1] != uint8('Z'): return ErrBadTime

  var cc, yy, mo, dd, hh, mi, ss: int32
  if not parseTwoDigits(src, off + 0, cc): return ErrBadTime
  if not parseTwoDigits(src, off + 2, yy): return ErrBadTime
  if not parseTwoDigits(src, off + 4, mo): return ErrBadTime
  if not parseTwoDigits(src, off + 6, dd): return ErrBadTime
  if not parseTwoDigits(src, off + 8, hh): return ErrBadTime
  if not parseTwoDigits(src, off + 10, mi): return ErrBadTime
  if not parseTwoDigits(src, off + 12, ss): return ErrBadTime

  let fullYear = cc * 100 + yy
  if mo < 1 or mo > 12: return ErrBadTime
  if dd < 1 or dd > daysInMonth(fullYear, mo): return ErrBadTime
  if hh < 0 or hh > 23: return ErrBadTime
  if mi < 0 or mi > 59: return ErrBadTime
  if ss < 0 or ss > 59: return ErrBadTime

  if n > 15:
    if src[off + 14] != uint8('.'): return ErrBadTime
    if n < 17: return ErrBadTime
    for i in 15 ..< (n - 1):
      let c = src[off + i]
      if c < uint8('0') or c > uint8('9'): return ErrBadTime
    # X.690 §11.7.3: DER forbids trailing '0' in fractional seconds
    if strictDer and src[off + n - 2] == uint8('0'):
      return ErrBadTime

  t.year = fullYear
  t.month = mo
  t.day = dd
  t.hour = hh
  t.minute = mi
  t.second = ss
  t.isGeneralized = true
  ErrOk

proc formatTimeBytes*(t: Asn1Time, dst: var array[20, uint8], outLen: var int32) =
  proc put2(buf: var array[20, uint8], idx: int32, v: int32) {.inline.} =
    buf[idx] = uint8(ord('0') + (v div 10))
    buf[idx + 1] = uint8(ord('0') + (v mod 10))
  var p = 0'i32
  if t.isGeneralized:
    put2(dst, p, t.year div 100); p += 2
    put2(dst, p, t.year mod 100); p += 2
  else:
    put2(dst, p, t.year mod 100); p += 2
  put2(dst, p, t.month); p += 2
  put2(dst, p, t.day); p += 2
  put2(dst, p, t.hour); p += 2
  put2(dst, p, t.minute); p += 2
  put2(dst, p, t.second); p += 2
  dst[p] = uint8('Z'); p += 1
  outLen = p

proc validateDerInteger*(src: openArray[uint8], off, n: int32, strictDer: bool): int32 =
  if n <= 0: return ErrNonCanonicalInt
  if n >= 2:
    let b0 = src[off]
    let b1 = src[off + 1]
    # X.690 §8.3.2: first 9 bits cannot be all 0s or all 1s
    if b0 == 0x00'u8 and (b1 and 0x80'u8) == 0'u8:
      if strictDer: return ErrNonCanonicalInt
    if b0 == 0xff'u8 and (b1 and 0x80'u8) != 0'u8:
      if strictDer: return ErrNonCanonicalInt
  ErrOk

proc validateDerBoolean*(src: openArray[uint8], off, n: int32, strictDer: bool): int32 =
  if n != 1: return ErrNonCanonicalBool
  let v = src[off]
  if strictDer and v != 0x00'u8 and v != 0xff'u8:
    return ErrNonCanonicalBool
  ErrOk

proc validateDerBitString*(src: openArray[uint8], off, n: int32, strictDer: bool): int32 =
  if n <= 0: return ErrBadBitString
  let unused = src[off]
  if unused > 7'u8: return ErrBadBitString
  if n == 1 and unused != 0'u8: return ErrBadBitString
  if strictDer and n > 1 and unused > 0'u8:
    let mask = uint8((1'u32 shl unused) - 1'u32)
    if (src[off + n - 1] and mask) != 0'u8:
      return ErrBadBitString
  ErrOk

proc validatePrintableString*(src: openArray[uint8], off, n: int32): int32 =
  for i in 0 ..< n:
    let c = src[off + i]
    let ok =
      (c >= uint8('A') and c <= uint8('Z')) or
      (c >= uint8('a') and c <= uint8('z')) or
      (c >= uint8('0') and c <= uint8('9')) or
      c == uint8(' ') or c == uint8('\'') or c == uint8('(') or c == uint8(')') or
      c == uint8('+') or c == uint8(',') or c == uint8('-') or c == uint8('.') or
      c == uint8('/') or c == uint8(':') or c == uint8('=') or c == uint8('?')
    if not ok: return ErrBadStringCharset
  ErrOk

proc validateIa5String*(src: openArray[uint8], off, n: int32): int32 =
  for i in 0 ..< n:
    if src[off + i] > 0x7f'u8: return ErrBadStringCharset
  ErrOk

proc validateUtf8String*(src: openArray[uint8], off, n: int32): int32 =
  var i = 0'i32
  while i < n:
    let b0 = src[off + i]
    if b0 < 0x80'u8:
      i += 1
    elif (b0 and 0xe0'u8) == 0xc0'u8:
      if i + 1 >= n or b0 < 0xc2'u8: return ErrBadStringCharset
      if (src[off + i + 1] and 0xc0'u8) != 0x80'u8: return ErrBadStringCharset
      i += 2
    elif (b0 and 0xf0'u8) == 0xe0'u8:
      if i + 2 >= n: return ErrBadStringCharset
      let b1 = src[off + i + 1]
      let b2 = src[off + i + 2]
      if (b1 and 0xc0'u8) != 0x80'u8 or (b2 and 0xc0'u8) != 0x80'u8: return ErrBadStringCharset
      if b0 == 0xe0'u8 and b1 < 0xa0'u8: return ErrBadStringCharset
      if b0 == 0xed'u8 and b1 >= 0xa0'u8: return ErrBadStringCharset # UTF-16 surrogates
      i += 3
    elif (b0 and 0xf8'u8) == 0xf0'u8:
      if i + 3 >= n or b0 > 0xf4'u8: return ErrBadStringCharset
      let b1 = src[off + i + 1]
      let b2 = src[off + i + 2]
      let b3 = src[off + i + 3]
      if (b1 and 0xc0'u8) != 0x80'u8 or (b2 and 0xc0'u8) != 0x80'u8 or (b3 and 0xc0'u8) != 0x80'u8:
        return ErrBadStringCharset
      if b0 == 0xf0'u8 and b1 < 0x90'u8: return ErrBadStringCharset
      if b0 == 0xf4'u8 and b1 >= 0x90'u8: return ErrBadStringCharset
      i += 4
    else:
      return ErrBadStringCharset
  ErrOk
