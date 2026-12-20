{.push checks: off.}

const
  MAX_PAX_KV* = 8
  MAX_PAX_KEY* = 48
  MAX_PAX_VAL* = 384

type
  PaxRecord* = object
    key*: array[MAX_PAX_KEY, uint8]
    keyLen*: int32
    val*: array[MAX_PAX_VAL, uint8]
    valLen*: int32

  PaxMap* = object
    items*: array[MAX_PAX_KV, PaxRecord]
    count*: int32

proc paxReset*(m: var PaxMap) =
  m.count = 0

proc paxSet*(m: var PaxMap, key: openArray[uint8], kLen: int, val: openArray[uint8], vLen: int): bool =
  if kLen <= 0 or kLen > MAX_PAX_KEY or vLen > MAX_PAX_VAL:
    return false
  # Overwrite existing key if present (PAX per-file overrides global)
  for i in 0 ..< int(m.count):
    if int(m.items[i].keyLen) == kLen:
      var eq = true
      for j in 0 ..< kLen:
        if m.items[i].key[j] != key[j]:
          eq = false
          break
      if eq:
        for j in 0 ..< vLen:
          m.items[i].val[j] = val[j]
        m.items[i].valLen = int32(vLen)
        return true
  if m.count >= MAX_PAX_KV:
    return false
  let idx = int(m.count)
  m.count += 1
  for j in 0 ..< kLen:
    m.items[idx].key[j] = key[j]
  m.items[idx].keyLen = int32(kLen)
  for j in 0 ..< vLen:
    m.items[idx].val[j] = val[j]
  m.items[idx].valLen = int32(vLen)
  true

proc paxSetStr*(m: var PaxMap, key: string, val: openArray[uint8], vLen: int): bool =
  var kbuf: array[MAX_PAX_KEY, uint8]
  if key.len > MAX_PAX_KEY:
    return false
  for i in 0 ..< key.len:
    kbuf[i] = uint8(key[i])
  paxSet(m, kbuf, key.len, val, vLen)

proc decimalDigits(n: int): int =
  if n < 10: return 1
  if n < 100: return 2
  if n < 1000: return 3
  if n < 10000: return 4
  5

proc formatPaxRecord*(rec: PaxRecord, dst: var openArray[uint8], pos: var int, cap: int): bool =
  # PAX line format: "<len> <key>=<value>\n" where <len> includes itself and '\n'
  let bodyLen = 1 + int(rec.keyLen) + 1 + int(rec.valLen) + 1
  var d = decimalDigits(bodyLen + 1)
  var total = d + bodyLen
  while decimalDigits(total) != d:
    d = decimalDigits(total)
    total = d + bodyLen
  if pos + total > cap:
    return false
  var tmp: array[8, uint8]
  var x = total
  var n = 0
  while x > 0:
    tmp[n] = uint8(ord('0') + (x mod 10))
    x = x div 10
    inc n
  for i in 0 ..< n:
    dst[pos] = tmp[n - 1 - i]
    inc pos
  dst[pos] = uint8(' ')
  inc pos
  for i in 0 ..< int(rec.keyLen):
    dst[pos] = rec.key[i]
    inc pos
  dst[pos] = uint8('=')
  inc pos
  for i in 0 ..< int(rec.valLen):
    dst[pos] = rec.val[i]
    inc pos
  dst[pos] = uint8('\n')
  inc pos
  true

proc encodePaxMap*(m: PaxMap, dst: var openArray[uint8], outLen: var int): bool =
  var pos = 0
  for i in 0 ..< int(m.count):
    if not formatPaxRecord(m.items[i], dst, pos, dst.len):
      return false
  outLen = pos
  true

proc decodePaxRecords*(src: openArray[uint8], srcOff: int, srcLen: int, m: var PaxMap): bool =
  var pos = 0
  while pos < srcLen:
    var recLen = 0
    let start = pos
    var digits = 0
    while pos < srcLen and src[srcOff + pos] >= uint8('0') and src[srcOff + pos] <= uint8('9'):
      recLen = recLen * 10 + int(src[srcOff + pos] - uint8('0'))
      inc pos
      inc digits
      if digits > 6:
        return false
    if digits == 0 or pos >= srcLen or src[srcOff + pos] != uint8(' '):
      return false
    inc pos
    if recLen < digits + 4 or start + recLen > srcLen:
      return false
    if src[srcOff + start + recLen - 1] != uint8('\n'):
      return false

    # Locate '=' between key and value
    let lineEnd = start + recLen - 1
    var eqPos = -1
    var k = pos
    while k < lineEnd:
      if src[srcOff + k] == uint8('='):
        eqPos = k
        break
      inc k
    if eqPos <= pos:
      return false

    let kLen = eqPos - pos
    let vLen = lineEnd - (eqPos + 1)
    if kLen > MAX_PAX_KEY or vLen > MAX_PAX_VAL:
      return false

    var kbuf: array[MAX_PAX_KEY, uint8]
    var vbuf: array[MAX_PAX_VAL, uint8]
    for i in 0 ..< kLen:
      kbuf[i] = src[srcOff + pos + i]
    for i in 0 ..< vLen:
      vbuf[i] = src[srcOff + eqPos + 1 + i]
    if not paxSet(m, kbuf, kLen, vbuf, vLen):
      return false

    pos = start + recLen
  true
