{.push checks: off.}

const
  StrPoolCap* = 65536
  MaxSyms* = 2048
  HashTabCap* = 4096 # power of 2
  InvalidSym* = -1'i32

type
  SymEntry* = object
    offset*: uint32
    length*: uint16
    hash*: uint64

var
  strPool*: array[StrPoolCap, char]
  strPoolLen*: int32 = 0
  symEntries*: array[MaxSyms, SymEntry]
  symCount*: int32 = 0
  hashTab*: array[HashTabCap, int32] # maps slot -> symId or -1

  symQuote*: int32 = InvalidSym
  symQuasiquote*: int32 = InvalidSym
  symUnquote*: int32 = InvalidSym
  symUnquoteSplicing*: int32 = InvalidSym
  symDefine*: int32 = InvalidSym
  symLambda*: int32 = InvalidSym
  symLet*: int32 = InvalidSym
  symIf*: int32 = InvalidSym
  symList*: int32 = InvalidSym
  symAppend*: int32 = InvalidSym
  symCons*: int32 = InvalidSym

proc fnv1aBytes*(data: ptr UncheckedArray[char], n: int): uint64 {.inline.} =
  var h = 14695981039346656037'u64
  for i in 0 ..< n:
    h = h xor uint64(ord(data[i]))
    h *= 1099511628211'u64
  h

proc bytesEq*(a: ptr UncheckedArray[char], b: ptr UncheckedArray[char], n: int): bool {.inline.} =
  for i in 0 ..< n:
    if a[i] != b[i]:
      return false
  true

proc allocStringBytes*(src: ptr UncheckedArray[char], n: int, outOff: var uint32): bool =
  if strPoolLen + int32(n) > StrPoolCap:
    return false
  outOff = uint32(strPoolLen)
  for i in 0 ..< n:
    strPool[strPoolLen + int32(i)] = src[i]
  strPoolLen += int32(n)
  true

proc internSlice*(src: ptr UncheckedArray[char], n: int): int32 =
  if n <= 0 or n > 65535:
    return InvalidSym
  let h = fnv1aBytes(src, n)
  let mask = HashTabCap - 1
  var idx = int(h and uint64(mask))
  while true:
    let existing = hashTab[idx]
    if existing == InvalidSym:
      break
    let ent = addr symEntries[existing]
    if int(ent.length) == n and ent.hash == h:
      let p = cast[ptr UncheckedArray[char]](addr strPool[ent.offset])
      if bytesEq(p, src, n):
        return existing
    idx = (idx + 1) and mask

  if symCount >= MaxSyms:
    return InvalidSym
  var off: uint32 = 0
  if not allocStringBytes(src, n, off):
    return InvalidSym
  let sid = symCount
  symCount += 1
  symEntries[sid] = SymEntry(offset: off, length: uint16(n), hash: h)
  hashTab[idx] = sid
  sid

proc internLit*(s: cstring): int32 =
  var n = 0
  while s[n] != '\0':
    n += 1
  internSlice(cast[ptr UncheckedArray[char]](s), n)

proc initInternTable*() =
  strPoolLen = 0
  symCount = 0
  for i in 0 ..< HashTabCap:
    hashTab[i] = InvalidSym
  symQuote = internLit("quote")
  symQuasiquote = internLit("quasiquote")
  symUnquote = internLit("unquote")
  symUnquoteSplicing = internLit("unquote-splicing")
  symDefine = internLit("define")
  symLambda = internLit("lambda")
  symLet = internLit("let")
  symIf = internLit("if")
  symList = internLit("list")
  symAppend = internLit("append")
  symCons = internLit("cons")
