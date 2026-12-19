{.push checks: off.}

import strpool, lexer, proto_ast

type
  ProtoParser* = object
    lex*: Lexer
    cur*: Token
    pool*: ptr StrPool
    schema*: ptr ProtoSchema

proc advance(p: var ProtoParser) {.inline.} =
  p.cur = p.lex.nextToken()

proc match(p: var ProtoParser, k: TokKind): bool =
  if p.cur.kind == k:
    p.advance()
    return true
  false

proc expect(p: var ProtoParser, k: TokKind) =
  if not p.match(k):
    p.schema[].errorCount += 1

proc parseQualifiedName(p: var ProtoParser): StrSpan =
  var buf: array[256, uint8]
  var pos: int32 = 0
  if p.cur.kind == tkDot:
    buf[pos] = uint8('.')
    pos += 1
    p.advance()
  while p.cur.kind == tkIdent:
    let sp = p.cur.span
    if pos + sp.len + 2 < 256:
      copyMem(addr buf[pos], addr p.pool[].buf[sp.off], sp.len)
      pos += sp.len
    p.advance()
    if p.cur.kind == tkDot:
      if pos + 1 < 256:
        buf[pos] = uint8('.')
        pos += 1
      p.advance()
    else:
      break
  p.pool[].pushBytes(cast[ptr UncheckedArray[uint8]](addr buf[0]), pos)

proc parseSignedInt(p: var ProtoParser): int32 =
  var neg = false
  if p.match(tkMinus):
    neg = true
  var v: int32 = 0
  if p.cur.kind == tkInt:
    v = int32(p.cur.intVal)
    p.advance()
  else:
    p.schema[].errorCount += 1
  if neg: -v else: v

proc skipBalancedBraces(p: var ProtoParser) =
  if not p.match(tkLBrace):
    return
  var depth = 1
  while depth > 0 and p.cur.kind != tkEof:
    if p.cur.kind == tkLBrace: depth += 1
    elif p.cur.kind == tkRBrace: depth -= 1
    p.advance()

proc parseOptionValue(p: var ProtoParser): StrSpan =
  if p.cur.kind == tkString or p.cur.kind == tkIdent:
    let s = p.cur.span
    p.advance()
    return s
  if p.cur.kind == tkInt or p.cur.kind == tkFloat:
    let s = p.cur.span
    p.advance()
    return s
  if p.cur.kind == tkLBrace:
    p.skipBalancedBraces()
    return p.pool[].pushCString("{...}")
  p.schema[].errorCount += 1
  StrSpan()

proc parseOptionStmt(p: var ProtoParser) =
  var key: StrSpan
  if p.match(tkLParen):
    key = p.parseQualifiedName()
    p.expect(tkRParen)
    while p.match(tkDot):
      discard p.parseQualifiedName()
  else:
    key = p.parseQualifiedName()
  p.expect(tkEq)
  let val = p.parseOptionValue()
  p.expect(tkSemi)
  if p.schema[].optCount < MaxOptions:
    p.schema[].options[p.schema[].optCount] = OptionDef(key: key, val: val)
    p.schema[].optCount += 1

proc parseInlineFieldOptions(p: var ProtoParser, optStart: var int16, optCount: var int16) =
  optStart = int16(p.schema[].optCount)
  optCount = 0
  if not p.match(tkLBracket):
    return
  while p.cur.kind != tkRBracket and p.cur.kind != tkEof:
    var key: StrSpan
    if p.match(tkLParen):
      key = p.parseQualifiedName()
      p.expect(tkRParen)
    else:
      key = p.parseQualifiedName()
    p.expect(tkEq)
    let val = p.parseOptionValue()
    if p.schema[].optCount < MaxOptions:
      p.schema[].options[p.schema[].optCount] = OptionDef(key: key, val: val)
      p.schema[].optCount += 1
      optCount += 1
    if not p.match(tkComma):
      break
  p.expect(tkRBracket)

proc parseEnumDef(p: var ProtoParser) =
  let name = if p.cur.kind == tkIdent: p.cur.span else: StrSpan()
  p.advance()
  p.expect(tkLBrace)
  let eIdx = p.schema[].enumCount
  if eIdx < MaxEnums:
    p.schema[].enums[eIdx] = EnumDef(
      name: name,
      allowAlias: false,
      valStart: int16(p.schema[].enumValCount),
      valCount: 0
    )
    p.schema[].enumCount += 1

  while p.cur.kind != tkRBrace and p.cur.kind != tkEof:
    if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "option"):
      p.advance()
      p.parseOptionStmt()
      if p.schema[].optCount > 0 and p.pool[].spanEqLit(p.schema[].options[p.schema[].optCount - 1].key, "allow_alias"):
        if eIdx < MaxEnums:
          p.schema[].enums[eIdx].allowAlias = true
    elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "reserved"):
      p.advance()
      while p.cur.kind != tkSemi and p.cur.kind != tkEof:
        p.advance()
      discard p.match(tkSemi)
    elif p.cur.kind == tkIdent:
      let vname = p.cur.span
      p.advance()
      p.expect(tkEq)
      let num = p.parseSignedInt()
      var os, oc: int16
      p.parseInlineFieldOptions(os, oc)
      p.expect(tkSemi)
      if p.schema[].enumValCount < MaxEnumVals and eIdx < MaxEnums:
        p.schema[].enumVals[p.schema[].enumValCount] = EnumValDef(name: vname, number: num)
        p.schema[].enumValCount += 1
        p.schema[].enums[eIdx].valCount += 1
    else:
      p.schema[].errorCount += 1
      p.advance()
  p.expect(tkRBrace)

proc parseMessageDef(p: var ProtoParser, parentIdx: int16) =
  let name = if p.cur.kind == tkIdent: p.cur.span else: StrSpan()
  p.advance()
  p.expect(tkLBrace)
  let mIdx = p.schema[].msgCount
  if mIdx < MaxMessages:
    p.schema[].msgs[mIdx] = MessageDef(
      name: name,
      parentMsg: parentIdx,
      fieldStart: int16(p.schema[].fieldCount),
      fieldCount: 0,
      oneofStart: int16(p.schema[].oneofCount),
      oneofCount: 0,
      resStart: int16(p.schema[].resCount),
      resCount: 0
    )
    p.schema[].msgCount += 1

  while p.cur.kind != tkRBrace and p.cur.kind != tkEof:
    if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "message"):
      p.advance()
      p.parseMessageDef(int16(mIdx))
    elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "enum"):
      p.advance()
      p.parseEnumDef()
    elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "option"):
      p.advance()
      p.parseOptionStmt()
    elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "reserved"):
      p.advance()
      while p.cur.kind != tkSemi and p.cur.kind != tkEof:
        if p.cur.kind == tkString:
          if p.schema[].resCount < MaxReserved and mIdx < MaxMessages:
            p.schema[].reserved[p.schema[].resCount] = ReservedRange(isName: true, name: p.cur.span)
            p.schema[].resCount += 1
            p.schema[].msgs[mIdx].resCount += 1
          p.advance()
        elif p.cur.kind == tkInt:
          let lo = int32(p.cur.intVal)
          var hi = lo
          p.advance()
          if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "to"):
            p.advance()
            if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "max"):
              hi = 536870911
              p.advance()
            elif p.cur.kind == tkInt:
              hi = int32(p.cur.intVal)
              p.advance()
          if p.schema[].resCount < MaxReserved and mIdx < MaxMessages:
            p.schema[].reserved[p.schema[].resCount] = ReservedRange(lo: lo, hi: hi, isName: false)
            p.schema[].resCount += 1
            p.schema[].msgs[mIdx].resCount += 1
        else:
          p.advance()
        discard p.match(tkComma)
      p.expect(tkSemi)
    elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "oneof"):
      p.advance()
      let oname = if p.cur.kind == tkIdent: p.cur.span else: StrSpan()
      p.advance()
      p.expect(tkLBrace)
      let oIdx = p.schema[].oneofCount
      if oIdx < MaxOneofs and mIdx < MaxMessages:
        p.schema[].oneofs[oIdx] = OneofDef(name: oname, fieldStart: int16(p.schema[].fieldCount), fieldCount: 0)
        p.schema[].oneofCount += 1
        p.schema[].msgs[mIdx].oneofCount += 1
      while p.cur.kind != tkRBrace and p.cur.kind != tkEof:
        if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "option"):
          p.advance()
          p.parseOptionStmt()
        else:
          let ftype = p.parseQualifiedName()
          let fname = if p.cur.kind == tkIdent: p.cur.span else: StrSpan()
          p.advance()
          p.expect(tkEq)
          let fnum = p.parseSignedInt()
          var os, oc: int16
          p.parseInlineFieldOptions(os, oc)
          p.expect(tkSemi)
          if p.schema[].fieldCount < MaxFields and mIdx < MaxMessages:
            p.schema[].fields[p.schema[].fieldCount] = FieldDef(
              name: fname, typeName: ftype, label: flSingular, number: fnum,
              oneofIdx: int16(oIdx), optStart: os, optCount: oc
            )
            p.schema[].fieldCount += 1
            p.schema[].msgs[mIdx].fieldCount += 1
            if oIdx < MaxOneofs:
              p.schema[].oneofs[oIdx].fieldCount += 1
      p.expect(tkRBrace)
    else:
      var lbl = flSingular
      var mk, mv: StrSpan
      var ftype: StrSpan
      if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "repeated"):
        lbl = flRepeated
        p.advance()
        ftype = p.parseQualifiedName()
      elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "optional"):
        lbl = flOptional
        p.advance()
        ftype = p.parseQualifiedName()
      elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "map"):
        lbl = flMap
        p.advance()
        p.expect(tkLAngle)
        mk = p.parseQualifiedName()
        p.expect(tkComma)
        mv = p.parseQualifiedName()
        p.expect(tkRAngle)
        ftype = p.pool[].pushCString("map")
      else:
        ftype = p.parseQualifiedName()

      let fname = if p.cur.kind == tkIdent: p.cur.span else: StrSpan()
      p.advance()
      p.expect(tkEq)
      let fnum = p.parseSignedInt()
      var os, oc: int16
      p.parseInlineFieldOptions(os, oc)
      p.expect(tkSemi)

      if p.schema[].fieldCount < MaxFields and mIdx < MaxMessages:
        # Check duplicate field number inside this message
        let fs = int32(p.schema[].msgs[mIdx].fieldStart)
        let fc = int32(p.schema[].msgs[mIdx].fieldCount)
        for j in fs ..< (fs + fc):
          if p.schema[].fields[j].number == fnum:
            p.schema[].duplicateTagCount += 1
        p.schema[].fields[p.schema[].fieldCount] = FieldDef(
          name: fname, typeName: ftype, mapKeyType: mk, mapValType: mv,
          label: lbl, number: fnum, oneofIdx: -1'i16, optStart: os, optCount: oc
        )
        p.schema[].fieldCount += 1
        p.schema[].msgs[mIdx].fieldCount += 1
  p.expect(tkRBrace)

proc parseServiceDef(p: var ProtoParser) =
  let sname = if p.cur.kind == tkIdent: p.cur.span else: StrSpan()
  p.advance()
  p.expect(tkLBrace)
  let sIdx = p.schema[].svcCount
  if sIdx < MaxServices:
    p.schema[].svcs[sIdx] = ServiceDef(name: sname, rpcStart: int16(p.schema[].rpcCount), rpcCount: 0)
    p.schema[].svcCount += 1
  while p.cur.kind != tkRBrace and p.cur.kind != tkEof:
    if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "option"):
      p.advance()
      p.parseOptionStmt()
    elif p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "rpc"):
      p.advance()
      let rname = if p.cur.kind == tkIdent: p.cur.span else: StrSpan()
      p.advance()
      p.expect(tkLParen)
      var cs = false
      if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "stream"):
        cs = true
        p.advance()
      let req = p.parseQualifiedName()
      p.expect(tkRParen)
      if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "returns"):
        p.advance()
      else:
        p.schema[].errorCount += 1
      p.expect(tkLParen)
      var ss = false
      if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "stream"):
        ss = true
        p.advance()
      let resp = p.parseQualifiedName()
      p.expect(tkRParen)
      if p.cur.kind == tkLBrace:
        p.advance()
        while p.cur.kind != tkRBrace and p.cur.kind != tkEof:
          if p.cur.kind == tkIdent and p.pool[].spanEqLit(p.cur.span, "option"):
            p.advance()
            p.parseOptionStmt()
          else:
            p.advance()
        p.expect(tkRBrace)
      else:
        p.expect(tkSemi)
      if p.schema[].rpcCount < MaxRpcs and sIdx < MaxServices:
        p.schema[].rpcs[p.schema[].rpcCount] = RpcDef(
          name: rname, reqType: req, respType: resp, clientStream: cs, serverStream: ss
        )
        p.schema[].rpcCount += 1
        p.schema[].svcs[sIdx].rpcCount += 1
    else:
      p.schema[].errorCount += 1
      p.advance()
  p.expect(tkRBrace)

proc parseProtoFile*(src: cstring, pool: var StrPool, schema: var ProtoSchema) =
  initSchema(schema)
  var parser = ProtoParser(pool: addr pool, schema: addr schema)
  initLexer(parser.lex, src, addr pool, false)
  parser.advance()

  while parser.cur.kind != tkEof:
    if parser.cur.kind == tkIdent and pool.spanEqLit(parser.cur.span, "syntax"):
      parser.advance()
      parser.expect(tkEq)
      if parser.cur.kind == tkString:
        schema.syntax = parser.cur.span
        parser.advance()
      parser.expect(tkSemi)
    elif parser.cur.kind == tkIdent and pool.spanEqLit(parser.cur.span, "package"):
      parser.advance()
      schema.pkg = parser.parseQualifiedName()
      parser.expect(tkSemi)
    elif parser.cur.kind == tkIdent and pool.spanEqLit(parser.cur.span, "import"):
      parser.advance()
      if parser.cur.kind == tkIdent and (pool.spanEqLit(parser.cur.span, "public") or pool.spanEqLit(parser.cur.span, "weak")):
        parser.advance()
      if parser.cur.kind == tkString:
        parser.advance()
      parser.expect(tkSemi)
    elif parser.cur.kind == tkIdent and pool.spanEqLit(parser.cur.span, "option"):
      parser.advance()
      parser.parseOptionStmt()
    elif parser.cur.kind == tkIdent and pool.spanEqLit(parser.cur.span, "message"):
      parser.advance()
      parser.parseMessageDef(-1'i16)
    elif parser.cur.kind == tkIdent and pool.spanEqLit(parser.cur.span, "enum"):
      parser.advance()
      parser.parseEnumDef()
    elif parser.cur.kind == tkIdent and pool.spanEqLit(parser.cur.span, "service"):
      parser.advance()
      parser.parseServiceDef()
    elif parser.cur.kind == tkSemi:
      parser.advance()
    else:
      schema.errorCount += 1
      parser.advance()
