{.push checks: off.}

import strpool, lexer, proto_ast

const
  MaxTextNodes* = 512

type
  TextValKind* = enum
    tvInt = 0
    tvFloat
    tvString
    tvIdent
    tvMessage
    tvList

  TextField* = object
    name*: StrSpan
    kind*: TextValKind
    intVal*: int64
    floatBits*: uint64
    strVal*: StrSpan
    childStart*: int16
    childCount*: int16
    schemaFieldIdx*: int16
    isAnyType*: bool

  TextProtoDoc* = object
    nodeCount*: int32
    nodes*: array[MaxTextNodes, TextField]
    unknownFields*: int32
    oneofConflicts*: int32
    errorCount*: int32

  TextParser = object
    lex: Lexer
    cur: Token
    pool: ptr StrPool
    schema: ptr ProtoSchema
    doc: ptr TextProtoDoc

proc advance(p: var TextParser) {.inline.} =
  p.cur = p.lex.nextToken()

proc match(p: var TextParser, k: TokKind): bool =
  if p.cur.kind == k:
    p.advance()
    return true
  false

proc parseMessageBody(p: var TextParser, closeTok: TokKind, msgIdx: int32, oneofMask: var uint32): tuple[start: int16, count: int16]

proc parseScalarOrMsgValue(p: var TextParser, fieldName: StrSpan, schemaFIdx: int32, outNode: var TextField) =
  outNode.name = fieldName
  outNode.schemaFieldIdx = int16(schemaFIdx)

  var childMsgIdx: int32 = -1
  if schemaFIdx >= 0:
    let f = p.schema[].fields[schemaFIdx]
    childMsgIdx = p.schema[].findMessage(p.pool[], f.typeName)

  if p.cur.kind == tkLBrace or p.cur.kind == tkLAngle:
    let closeTok = if p.cur.kind == tkLBrace: tkRBrace else: tkRAngle
    p.advance()
    var subMask: uint32 = 0
    let sub = p.parseMessageBody(closeTok, childMsgIdx, subMask)
    outNode.kind = tvMessage
    outNode.childStart = sub.start
    outNode.childCount = sub.count
  elif p.cur.kind == tkLBracket:
    p.advance()
    outNode.kind = tvList
    let listStart = int16(p.doc[].nodeCount)
    var listCount: int16 = 0
    while p.cur.kind != tkRBracket and p.cur.kind != tkEof:
      let slot = p.doc[].nodeCount
      if slot < MaxTextNodes:
        p.doc[].nodeCount += 1
        p.parseScalarOrMsgValue(fieldName, schemaFIdx, p.doc[].nodes[slot])
        listCount += 1
      else:
        p.advance()
      if not p.match(tkComma):
        break
    discard p.match(tkRBracket)
    outNode.childStart = listStart
    outNode.childCount = listCount
  elif p.cur.kind == tkMinus:
    p.advance()
    if p.cur.kind == tkInt:
      outNode.kind = tvInt
      outNode.intVal = -p.cur.intVal
      p.advance()
    elif p.cur.kind == tkFloat:
      outNode.kind = tvFloat
      outNode.floatBits = p.cur.floatBits xor 0x8000000000000000'u64
      p.advance()
    else:
      p.doc[].errorCount += 1
  elif p.cur.kind == tkInt:
    outNode.kind = tvInt
    outNode.intVal = p.cur.intVal
    p.advance()
  elif p.cur.kind == tkFloat:
    outNode.kind = tvFloat
    outNode.floatBits = p.cur.floatBits
    p.advance()
  elif p.cur.kind == tkString:
    outNode.kind = tvString
    outNode.strVal = p.cur.span
    p.advance()
  elif p.cur.kind == tkIdent:
    outNode.kind = tvIdent
    outNode.strVal = p.cur.span
    p.advance()
  else:
    p.doc[].errorCount += 1
    p.advance()

proc parseMessageBody(p: var TextParser, closeTok: TokKind, msgIdx: int32, oneofMask: var uint32): tuple[start: int16, count: int16] =
  let baseStart = int16(p.doc[].nodeCount)
  var localCount: int16 = 0
  # Reserve contiguous slots at the end? Since nested children allocate dynamically,
  # record first child index and count; flatten links cleanly by checking slot bounds.
  while p.cur.kind != closeTok and p.cur.kind != tkEof:
    var fname: StrSpan
    var isAny = false
    if p.match(tkLBracket):
      isAny = true
      let urlStart = p.pool[].beginConcatString()
      while p.cur.kind != tkRBracket and p.cur.kind != tkEof:
        if p.cur.kind == tkIdent:
          let sp = p.cur.span
          p.pool[].appendUnescapedSegment(cast[ptr UncheckedArray[uint8]](addr p.pool[].buf[0]), sp.off, sp.off + sp.len)
        elif p.cur.kind == tkDot:
          let d = uint8('.')
          p.pool[].appendUnescapedSegment(cast[ptr UncheckedArray[uint8]](unsafeAddr d), 0, 1)
        elif p.cur.kind == tkSlash:
          let sl = uint8('/')
          p.pool[].appendUnescapedSegment(cast[ptr UncheckedArray[uint8]](unsafeAddr sl), 0, 1)
        p.advance()
      fname = p.pool[].finishConcatString(urlStart)
      discard p.match(tkRBracket)
    elif p.cur.kind == tkIdent:
      fname = p.cur.span
      p.advance()
    else:
      p.doc[].errorCount += 1
      p.advance()
      continue

    let hasColon = p.match(tkColon)
    if not hasColon and p.cur.kind != tkLBrace and p.cur.kind != tkLAngle:
      p.doc[].errorCount += 1

    var sfIdx: int32 = -1
    if not isAny and msgIdx >= 0:
      sfIdx = p.schema[].findField(p.pool[], msgIdx, fname)
      if sfIdx < 0:
        p.doc[].unknownFields += 1
      else:
        let oi = p.schema[].fields[sfIdx].oneofIdx
        if oi >= 0'i16:
          let bit = 1'u32 shl (uint32(oi) and 31'u32)
          if (oneofMask and bit) != 0'u32:
            p.doc[].oneofConflicts += 1
          oneofMask = oneofMask or bit

    let slot = p.doc[].nodeCount
    if slot < MaxTextNodes:
      p.doc[].nodeCount += 1
      p.doc[].nodes[slot] = TextField(isAnyType: isAny)
      p.parseScalarOrMsgValue(fname, sfIdx, p.doc[].nodes[slot])
      localCount += 1
    else:
      var dummy: TextField
      p.parseScalarOrMsgValue(fname, sfIdx, dummy)

    if not p.match(tkSemi):
      discard p.match(tkComma)

  if closeTok != tkEof:
    discard p.match(closeTok)
  (baseStart, localCount)

proc parseTextProto*(src: cstring, pool: var StrPool, schema: var ProtoSchema, rootMsgName: cstring, doc: var TextProtoDoc) =
  doc.nodeCount = 0
  doc.unknownFields = 0
  doc.oneofConflicts = 0
  doc.errorCount = 0

  var p = TextParser(pool: addr pool, schema: addr schema, doc: addr doc)
  initLexer(p.lex, src, addr pool, true)
  p.advance()

  let rootSpan = pool.pushCString(rootMsgName)
  let rootIdx = schema.findMessage(pool, rootSpan)
  var oneofMask: uint32 = 0
  discard p.parseMessageBody(tkEof, rootIdx, oneofMask)
