{.push checks: off.}

import strpool

type
  TokKind* = enum
    tkEof = 0
    tkError
    tkIdent
    tkInt
    tkFloat
    tkString
    tkLBrace
    tkRBrace
    tkLBracket
    tkRBracket
    tkLParen
    tkRParen
    tkLAngle
    tkRAngle
    tkSemi
    tkColon
    tkComma
    tkDot
    tkSlash
    tkEq
    tkMinus

  Token* = object
    kind*: TokKind
    span*: StrSpan
    intVal*: int64
    floatBits*: uint64

  Lexer* = object
    src*: ptr UncheckedArray[uint8]
    len*: int32
    pos*: int32
    pool*: ptr StrPool
    hashComments*: bool

proc initLexer*(lex: var Lexer, input: cstring, pool: ptr StrPool, hashComments: bool) =
  lex.src = cast[ptr UncheckedArray[uint8]](input)
  var n: int32 = 0
  while lex.src[n] != 0'u8:
    n += 1
  lex.len = n
  lex.pos = 0
  lex.pool = pool
  lex.hashComments = hashComments

proc isIdentStart(c: uint8): bool {.inline.} =
  (c >= uint8('a') and c <= uint8('z')) or (c >= uint8('A') and c <= uint8('Z')) or c == uint8('_')

proc isIdentCont(c: uint8): bool {.inline.} =
  isIdentStart(c) or (c >= uint8('0') and c <= uint8('9'))

proc skipWsAndComments(lex: var Lexer) =
  while lex.pos < lex.len:
    let c = lex.src[lex.pos]
    if c == uint8(' ') or c == uint8('\t') or c == uint8('\n') or c == uint8('\r'):
      lex.pos += 1
    elif lex.hashComments and c == uint8('#'):
      while lex.pos < lex.len and lex.src[lex.pos] != uint8('\n'):
        lex.pos += 1
    elif c == uint8('/') and lex.pos + 1 < lex.len and lex.src[lex.pos + 1] == uint8('/'):
      lex.pos += 2
      while lex.pos < lex.len and lex.src[lex.pos] != uint8('\n'):
        lex.pos += 1
    elif c == uint8('/') and lex.pos + 1 < lex.len and lex.src[lex.pos + 1] == uint8('*'):
      lex.pos += 2
      while lex.pos + 1 < lex.len and not (lex.src[lex.pos] == uint8('*') and lex.src[lex.pos + 1] == uint8('/')):
        lex.pos += 1
      if lex.pos + 1 < lex.len:
        lex.pos += 2
      else:
        lex.pos = lex.len
    else:
      break

proc lexString(lex: var Lexer): Token =
  # C-style adjacent string literal concatenation ("abc" "def")
  let startOff = lex.pool[].beginConcatString()
  while true:
    let quote = lex.src[lex.pos]
    lex.pos += 1
    let segStart = lex.pos
    while lex.pos < lex.len and lex.src[lex.pos] != quote:
      if lex.src[lex.pos] == uint8('\\') and lex.pos + 1 < lex.len:
        lex.pos += 2
      else:
        lex.pos += 1
    lex.pool[].appendUnescapedSegment(lex.src, segStart, lex.pos)
    if lex.pos < lex.len and lex.src[lex.pos] == quote:
      lex.pos += 1
    lex.skipWsAndComments()
    if lex.pos < lex.len and (lex.src[lex.pos] == uint8('"') or lex.src[lex.pos] == uint8('\'')):
      continue
    break
  let sp = lex.pool[].finishConcatString(startOff)
  Token(kind: tkString, span: sp)

proc lexNumber(lex: var Lexer): Token =
  let start = lex.pos
  if lex.src[lex.pos] == uint8('0') and lex.pos + 1 < lex.len and
     (lex.src[lex.pos + 1] == uint8('x') or lex.src[lex.pos + 1] == uint8('X')):
    lex.pos += 2
    var v: uint64 = 0
    while lex.pos < lex.len:
      let c = lex.src[lex.pos]
      if c >= uint8('0') and c <= uint8('9'):
        v = (v shl 4) or uint64(c - uint8('0'))
      elif c >= uint8('a') and c <= uint8('f'):
        v = (v shl 4) or uint64(c - uint8('a') + 10'u8)
      elif c >= uint8('A') and c <= uint8('F'):
        v = (v shl 4) or uint64(c - uint8('A') + 10'u8)
      else:
        break
      lex.pos += 1
    return Token(kind: tkInt, span: lex.pool[].pushBytes(cast[ptr UncheckedArray[uint8]](addr lex.src[start]), lex.pos - start), intVal: cast[int64](v))

  var isFloat = false
  if lex.src[lex.pos] == uint8('.'):
    isFloat = true
  while lex.pos < lex.len and lex.src[lex.pos] >= uint8('0') and lex.src[lex.pos] <= uint8('9'):
    lex.pos += 1
  if lex.pos < lex.len and lex.src[lex.pos] == uint8('.'):
    isFloat = true
    lex.pos += 1
    while lex.pos < lex.len and lex.src[lex.pos] >= uint8('0') and lex.src[lex.pos] <= uint8('9'):
      lex.pos += 1
  if lex.pos < lex.len and (lex.src[lex.pos] == uint8('e') or lex.src[lex.pos] == uint8('E')):
    isFloat = true
    lex.pos += 1
    if lex.pos < lex.len and (lex.src[lex.pos] == uint8('+') or lex.src[lex.pos] == uint8('-')):
      lex.pos += 1
    while lex.pos < lex.len and lex.src[lex.pos] >= uint8('0') and lex.src[lex.pos] <= uint8('9'):
      lex.pos += 1
  if lex.pos < lex.len and (lex.src[lex.pos] == uint8('f') or lex.src[lex.pos] == uint8('F')):
    isFloat = true
    lex.pos += 1

  let slen = lex.pos - start
  let sp = lex.pool[].pushBytes(cast[ptr UncheckedArray[uint8]](addr lex.src[start]), slen)
  if not isFloat:
    var acc: int64 = 0
    if slen > 1 and lex.src[start] == uint8('0'):
      for i in start ..< lex.pos:
        if lex.src[i] >= uint8('0') and lex.src[i] <= uint8('7'):
          acc = (acc shl 3) + int64(lex.src[i] - uint8('0'))
    else:
      for i in start ..< lex.pos:
        acc = acc * 10 + int64(lex.src[i] - uint8('0'))
    return Token(kind: tkInt, span: sp, intVal: acc)

  var fval: float64 = 0.0
  var frac: float64 = 0.1
  var afterDot = false
  for i in start ..< lex.pos:
    let c = lex.src[i]
    if c == uint8('.'):
      afterDot = true
    elif c >= uint8('0') and c <= uint8('9'):
      if not afterDot:
        fval = fval * 10.0 + float64(c - uint8('0'))
      else:
        fval = fval + float64(c - uint8('0')) * frac
        frac *= 0.1
    elif c == uint8('e') or c == uint8('E') or c == uint8('f') or c == uint8('F'):
      break
  Token(kind: tkFloat, span: sp, floatBits: cast[uint64](fval))

proc nextToken*(lex: var Lexer): Token =
  lex.skipWsAndComments()
  if lex.pos >= lex.len:
    return Token(kind: tkEof)

  let c = lex.src[lex.pos]
  if c == uint8('"') or c == uint8('\''):
    return lex.lexString()
  if (c >= uint8('0') and c <= uint8('9')) or
     (c == uint8('.') and lex.pos + 1 < lex.len and lex.src[lex.pos + 1] >= uint8('0') and lex.src[lex.pos + 1] <= uint8('9')):
    return lex.lexNumber()
  if isIdentStart(c):
    let start = lex.pos
    while lex.pos < lex.len and isIdentCont(lex.src[lex.pos]):
      lex.pos += 1
    let sp = lex.pool[].pushBytes(cast[ptr UncheckedArray[uint8]](addr lex.src[start]), lex.pos - start)
    return Token(kind: tkIdent, span: sp)

  lex.pos += 1
  case char(c)
  of '{': Token(kind: tkLBrace)
  of '}': Token(kind: tkRBrace)
  of '[': Token(kind: tkLBracket)
  of ']': Token(kind: tkRBracket)
  of '(': Token(kind: tkLParen)
  of ')': Token(kind: tkRParen)
  of '<': Token(kind: tkLAngle)
  of '>': Token(kind: tkRAngle)
  of ';': Token(kind: tkSemi)
  of ':': Token(kind: tkColon)
  of ',': Token(kind: tkComma)
  of '.': Token(kind: tkDot)
  of '/': Token(kind: tkSlash)
  of '=': Token(kind: tkEq)
  of '-': Token(kind: tkMinus)
  else: Token(kind: tkError)
