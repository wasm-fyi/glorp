{.push checks: off.}

import intern
import ast

type
  Reader* = object
    buf*: ptr UncheckedArray[char]
    len*: int32
    pos*: int32
    ok*: bool

  ReaderMacroProc* = proc(r: var Reader): int32 {.nimcall.}

const
  StrScratchCap = 4096
  VecScratchCap = 1024

var
  strScratch: array[StrScratchCap, char]
  vecScratch: array[VecScratchCap, int32]
  dispatchTab: array[256, ReaderMacroProc]
  dispatchReady: bool = false

proc isWs(c: char): bool {.inline.} =
  c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\f'

proc isDelim(c: char): bool {.inline.} =
  isWs(c) or c == '(' or c == ')' or c == '"' or c == ';' or c == '\'' or c == '`' or c == ',' or c == '[' or c == ']'

proc skipWsAndComments(r: var Reader) =
  while r.pos < r.len:
    let c = r.buf[r.pos]
    if isWs(c):
      r.pos += 1
    elif c == ';':
      while r.pos < r.len and r.buf[r.pos] != '\n':
        r.pos += 1
    elif c == '#' and r.pos + 1 < r.len and r.buf[r.pos + 1] == '|':
      # Nested #| ... |# block comments (Common Lisp / R6RS Scheme)
      r.pos += 2
      var depth = 1
      while r.pos < r.len and depth > 0:
        if r.pos + 1 < r.len and r.buf[r.pos] == '#' and r.buf[r.pos + 1] == '|':
          depth += 1
          r.pos += 2
        elif r.pos + 1 < r.len and r.buf[r.pos] == '|' and r.buf[r.pos + 1] == '#':
          depth -= 1
          r.pos += 2
        else:
          r.pos += 1
      if depth != 0:
        r.ok = false
        return
    else:
      break

proc readForm*(r: var Reader, depth: int32): int32

proc readListTail(r: var Reader, closeCh: char, depth: int32): int32 =
  r.skipWsAndComments()
  if not r.ok or r.pos >= r.len:
    r.ok = false
    return -1
  let c = r.buf[r.pos]
  if c == closeCh:
    r.pos += 1
    return NilNode
  # Check for dotted pair '.' followed by delimiter
  if c == '.' and (r.pos + 1 >= r.len or isDelim(r.buf[r.pos + 1])):
    r.pos += 1
    let tail = readForm(r, depth + 1)
    if not r.ok or tail < 0:
      r.ok = false
      return -1
    r.skipWsAndComments()
    if r.pos >= r.len or r.buf[r.pos] != closeCh:
      r.ok = false
      return -1
    r.pos += 1
    return tail
  let carVal = readForm(r, depth + 1)
  if not r.ok or carVal < 0:
    return -1
  let cdrVal = readListTail(r, closeCh, depth)
  if not r.ok or cdrVal < 0:
    return -1
  mkCons(carVal, cdrVal)

proc macroOpenParen(r: var Reader): int32 =
  r.pos += 1
  readListTail(r, ')', 1)

proc macroOpenBracket(r: var Reader): int32 =
  r.pos += 1
  readListTail(r, ']', 1)

proc macroCloseErr(r: var Reader): int32 =
  r.ok = false
  -1

proc macroQuote(r: var Reader): int32 =
  r.pos += 1
  let f = readForm(r, 1)
  if not r.ok or f < 0:
    return -1
  wrapUnary(symQuote, f)

proc macroQuasiquote(r: var Reader): int32 =
  r.pos += 1
  let f = readForm(r, 1)
  if not r.ok or f < 0:
    return -1
  wrapUnary(symQuasiquote, f)

proc macroUnquote(r: var Reader): int32 =
  r.pos += 1
  if r.pos < r.len and r.buf[r.pos] == '@':
    r.pos += 1
    let f = readForm(r, 1)
    if not r.ok or f < 0:
      return -1
    return wrapUnary(symUnquoteSplicing, f)
  let f = readForm(r, 1)
  if not r.ok or f < 0:
    return -1
  wrapUnary(symUnquote, f)

proc hexVal(c: char): int32 {.inline.} =
  if c >= '0' and c <= '9': return int32(ord(c) - ord('0'))
  if c >= 'a' and c <= 'f': return int32(ord(c) - ord('a') + 10)
  if c >= 'A' and c <= 'F': return int32(ord(c) - ord('A') + 10)
  -1

proc macroString(r: var Reader): int32 =
  r.pos += 1
  var n = 0
  while r.pos < r.len:
    let c = r.buf[r.pos]
    if c == '"':
      r.pos += 1
      return mkString(cast[ptr UncheckedArray[char]](addr strScratch[0]), n)
    if c == '\\':
      r.pos += 1
      if r.pos >= r.len:
        r.ok = false
        return -1
      let esc = r.buf[r.pos]
      r.pos += 1
      var outC = esc
      if esc == 'n': outC = '\n'
      elif esc == 't': outC = '\t'
      elif esc == 'r': outC = '\r'
      elif esc == '\\': outC = '\\'
      elif esc == '"': outC = '"'
      elif esc == 'x' and r.pos + 1 < r.len:
        let h1 = hexVal(r.buf[r.pos])
        let h2 = hexVal(r.buf[r.pos + 1])
        if h1 >= 0 and h2 >= 0:
          outC = chr((h1 shl 4) or h2)
          r.pos += 2
      if n >= StrScratchCap:
        r.ok = false
        return -1
      strScratch[n] = outC
      n += 1
    else:
      if n >= StrScratchCap:
        r.ok = false
        return -1
      strScratch[n] = c
      n += 1
      r.pos += 1
  r.ok = false
  -1

proc parseRadixInt(buf: ptr UncheckedArray[char], startPos: int32, endPos: int32, radix: int64, outVal: var int64): bool =
  if startPos >= endPos:
    return false
  var p = startPos
  var neg = false
  if buf[p] == '-':
    neg = true
    p += 1
  elif buf[p] == '+':
    p += 1
  if p >= endPos:
    return false
  var acc: uint64 = 0
  while p < endPos:
    let c = buf[p]
    var d: int64 = -1
    if c >= '0' and c <= '9': d = int64(ord(c) - ord('0'))
    elif c >= 'a' and c <= 'f': d = int64(ord(c) - ord('a') + 10)
    elif c >= 'A' and c <= 'F': d = int64(ord(c) - ord('A') + 10)
    if d < 0 or d >= radix:
      return false
    acc = acc * uint64(radix) + uint64(d)
    p += 1
  outVal = (if neg: -cast[int64](acc) else: cast[int64](acc))
  true

proc macroHash(r: var Reader): int32 =
  r.pos += 1
  if r.pos >= r.len:
    r.ok = false
    return -1
  let c = r.buf[r.pos]
  if c == '(':
    r.pos += 1
    var cnt = 0
    while true:
      r.skipWsAndComments()
      if not r.ok or r.pos >= r.len:
        r.ok = false
        return -1
      if r.buf[r.pos] == ')':
        r.pos += 1
        return mkVector(cast[ptr UncheckedArray[int32]](addr vecScratch[0]), cnt)
      let el = readForm(r, 1)
      if not r.ok or el < 0 or cnt >= VecScratchCap:
        r.ok = false
        return -1
      vecScratch[cnt] = el
      cnt += 1
  elif c == 't' or c == 'T':
    if r.pos + 1 >= r.len or isDelim(r.buf[r.pos + 1]):
      r.pos += 1
      return mkBool(true)
  elif c == 'f' or c == 'F':
    if r.pos + 1 >= r.len or isDelim(r.buf[r.pos + 1]):
      r.pos += 1
      return mkBool(false)
  elif c == '\\':
    r.pos += 1
    if r.pos >= r.len:
      r.ok = false
      return -1
    let start = r.pos
    if isDelim(r.buf[r.pos]):
      let ch = r.buf[r.pos]
      r.pos += 1
      return mkChar(int32(ord(ch)))
    while r.pos < r.len and not isDelim(r.buf[r.pos]):
      r.pos += 1
    let n = r.pos - start
    if n == 1:
      return mkChar(int32(ord(r.buf[start])))
    if n == 5 and r.buf[start] == 's' and r.buf[start + 1] == 'p' and r.buf[start + 2] == 'a' and r.buf[start + 3] == 'c' and r.buf[start + 4] == 'e':
      return mkChar(int32(ord(' ')))
    if n == 7 and r.buf[start] == 'n' and r.buf[start + 1] == 'e' and r.buf[start + 2] == 'w' and r.buf[start + 3] == 'l' and r.buf[start + 4] == 'i' and r.buf[start + 5] == 'n' and r.buf[start + 6] == 'e':
      return mkChar(int32(ord('\n')))
    if n == 3 and r.buf[start] == 't' and r.buf[start + 1] == 'a' and r.buf[start + 2] == 'b':
      return mkChar(int32(ord('\t')))
    return mkChar(int32(ord(r.buf[start])))
  elif c == 'x' or c == 'X' or c == 'b' or c == 'B' or c == 'o' or c == 'O':
    let radix: int64 = (if c == 'x' or c == 'X': 16 elif c == 'b' or c == 'B': 2 else: 8)
    r.pos += 1
    let start = r.pos
    while r.pos < r.len and not isDelim(r.buf[r.pos]):
      r.pos += 1
    var val: int64 = 0
    if parseRadixInt(r.buf, start, r.pos, radix, val):
      return mkInt(val)
    r.ok = false
    return -1
  elif c == '\'':
    # Common Lisp #'fn -> (function fn)
    r.pos += 1
    let f = readForm(r, 1)
    if not r.ok or f < 0:
      return -1
    let fnSym = internLit("function")
    return wrapUnary(fnSym, f)
  r.ok = false
  -1

proc initReaderDispatch*() =
  if dispatchReady:
    return
  for i in 0 ..< 256:
    dispatchTab[i] = nil
  dispatchTab[ord('(')] = macroOpenParen
  dispatchTab[ord('[')] = macroOpenBracket
  dispatchTab[ord(')')] = macroCloseErr
  dispatchTab[ord(']')] = macroCloseErr
  dispatchTab[ord('\'')] = macroQuote
  dispatchTab[ord('`')] = macroQuasiquote
  dispatchTab[ord(',')] = macroUnquote
  dispatchTab[ord('"')] = macroString
  dispatchTab[ord('#')] = macroHash
  dispatchReady = true

proc readAtom(r: var Reader): int32 =
  let start = r.pos
  while r.pos < r.len and not isDelim(r.buf[r.pos]):
    r.pos += 1
  let n = r.pos - start
  if n <= 0:
    r.ok = false
    return -1
  if n == 1 and r.buf[start] == '.':
    r.ok = false
    return -1
  # Check integer literal first
  var iv: int64 = 0
  if parseRadixInt(r.buf, start, r.pos, 10, iv):
    return mkInt(iv)
  # Otherwise intern as symbol (case-folded or exact; Scheme/modern Lisp exact)
  let p = cast[ptr UncheckedArray[char]](addr r.buf[start])
  let sid = internSlice(p, int(n))
  mkSymbol(sid)

proc readForm*(r: var Reader, depth: int32): int32 =
  if depth > 128:
    r.ok = false
    return -1
  r.skipWsAndComments()
  if not r.ok or r.pos >= r.len:
    return -1
  let c = r.buf[r.pos]
  let handler = dispatchTab[ord(c)]
  if handler != nil:
    return handler(r)
  readAtom(r)

proc parseSingle*(src: cstring, slen: int32, outNode: var int32): bool =
  initReaderDispatch()
  var r = Reader(buf: cast[ptr UncheckedArray[char]](src), len: slen, pos: 0, ok: true)
  outNode = readForm(r, 0)
  if not r.ok or outNode < 0:
    return false
  r.skipWsAndComments()
  r.ok and r.pos == r.len

proc parseAll*(src: cstring, slen: int32, outForms: ptr UncheckedArray[int32], maxForms: int32, outCount: var int32): bool =
  initReaderDispatch()
  var r = Reader(buf: cast[ptr UncheckedArray[char]](src), len: slen, pos: 0, ok: true)
  outCount = 0
  while true:
    r.skipWsAndComments()
    if not r.ok:
      return false
    if r.pos >= r.len:
      return true
    if outCount >= maxForms:
      return false
    let f = readForm(r, 0)
    if not r.ok or f < 0:
      return false
    outForms[outCount] = f
    outCount += 1
