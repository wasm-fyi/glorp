{.push checks: off.}

import grammar

const
  MAX_TOKENS* = 1024

type
  Token* = object
    kind*: uint16
    val*: int32
    identHash*: uint32
    line*: uint16

var
  gTokens*: array[MAX_TOKENS, Token]
  gNumTokens*: int32 = 0

proc isAlpha(c: char): bool {.inline.} =
  (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_'

proc isDigit(c: char): bool {.inline.} =
  c >= '0' and c <= '9'

proc matchKw(p: ptr UncheckedArray[char], start: int, length: int, kw: cstring): bool =
  var i = 0
  while i < length and kw[i] != '\0':
    if p[start + i] != kw[i]:
      return false
    i += 1
  return i == length and kw[i] == '\0'

proc hashIdent(p: ptr UncheckedArray[char], start: int, length: int): uint32 =
  var h = 2166136261'u32
  for i in 0 ..< length:
    h = (h xor uint32(ord(p[start + i]))) * 16777619'u32
  h

proc tokenize*(src: cstring, srcLen: int): int32 =
  let p = cast[ptr UncheckedArray[char]](src)
  gNumTokens = 0
  var i = 0
  var line = 1'u16

  while i < srcLen and gNumTokens < MAX_TOKENS - 1:
    let c = p[i]
    if c == ' ' or c == '\t' or c == '\r':
      i += 1
      continue
    if c == '\n':
      line += 1
      i += 1
      continue
    if c == '/' and i + 1 < srcLen and p[i + 1] == '/':
      i += 2
      while i < srcLen and p[i] != '\n':
        i += 1
      continue

    if isAlpha(c):
      let start = i
      i += 1
      while i < srcLen and (isAlpha(p[i]) or isDigit(p[i])):
        i += 1
      let ln = i - start
      var kind = T_IDENT
      if matchKw(p, start, ln, "let"): kind = T_LET
      elif matchKw(p, start, ln, "if"): kind = T_IF
      elif matchKw(p, start, ln, "else"): kind = T_ELSE
      elif matchKw(p, start, ln, "while"): kind = T_WHILE
      elif matchKw(p, start, ln, "int"): kind = T_TY_INT
      elif matchKw(p, start, ln, "bool"): kind = T_TY_BOOL
      elif matchKw(p, start, ln, "true"): kind = T_TRUE
      elif matchKw(p, start, ln, "false"): kind = T_FALSE

      gTokens[gNumTokens] = Token(
        kind: kind,
        val: 0'i32,
        identHash: hashIdent(p, start, ln),
        line: line
      )
      gNumTokens += 1
      continue

    if isDigit(c):
      var v = 0'i32
      while i < srcLen and isDigit(p[i]):
        v = v * 10'i32 + int32(ord(p[i]) - ord('0'))
        i += 1
      gTokens[gNumTokens] = Token(kind: T_INT, val: v, identHash: 0'u32, line: line)
      gNumTokens += 1
      continue

    var kind = T_ERROR
    var adv = 1
    case c
    of '(': kind = T_LPAREN
    of ')': kind = T_RPAREN
    of '{': kind = T_LBRACE
    of '}': kind = T_RBRACE
    of ':': kind = T_COLON
    of ';': kind = T_SEMI
    of '+': kind = T_PLUS
    of '-': kind = T_MINUS
    of '*': kind = T_STAR
    of '/': kind = T_SLASH
    of '%': kind = T_PERCENT
    of '<': kind = T_LT
    of '=':
      if i + 1 < srcLen and p[i + 1] == '=':
        kind = T_EQEQ
        adv = 2
      else:
        kind = T_EQ
    of '&':
      if i + 1 < srcLen and p[i + 1] == '&':
        kind = T_ANDAND
        adv = 2
      else:
        kind = T_ERROR
    of '|':
      if i + 1 < srcLen and p[i + 1] == '|':
        kind = T_OROR
        adv = 2
      else:
        kind = T_ERROR
    of '!': kind = T_BANG
    else: kind = T_ERROR

    gTokens[gNumTokens] = Token(kind: kind, val: 0'i32, identHash: 0'u32, line: line)
    gNumTokens += 1
    i += adv

  gTokens[gNumTokens] = Token(kind: T_EOF, val: 0'i32, identHash: 0'u32, line: line)
  gNumTokens += 1
  return gNumTokens
