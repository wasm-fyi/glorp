proc exnCheckBudget*(steps: int32, budget: int32, patId: int32) {.importc: "exn_check_budget", cdecl.}

const
  MAX_NODES* = 128
  MAX_INSNS* = 256
  MAX_GROUPS* = 8
  MAX_CCLASS* = 32

type
  NodeKind* = enum
    nkLiteral
    nkAny
    nkClass
    nkNegClass
    nkAnchorStart
    nkAnchorEnd
    nkConcat
    nkAlt
    nkRepeat
    nkGroup
    nkBackref
    nkEmpty

  CharRange* = object
    lo*: uint8
    hi*: uint8

  RegexNode* = object
    kind*: NodeKind
    ch*: uint8
    a*: int32
    b*: int32
    minRep*: int32
    maxRep*: int32
    lazy*: bool
    groupId*: int32
    classIdx*: int32
    classLen*: int32

  InsnKind* = enum
    ikLiteral
    ikAny
    ikClass
    ikNegClass
    ikAnchorStart
    ikAnchorEnd
    ikSplit
    ikJmp
    ikSaveStart
    ikSaveEnd
    ikBackref
    ikMatch

  Insn* = object
    kind*: InsnKind
    ch*: uint8
    x*: int32
    y*: int32
    classIdx*: int32
    classLen*: int32

  RegexProgram* = object
    nodes*: array[MAX_NODES, RegexNode]
    nodeCount*: int32
    classes*: array[MAX_CCLASS, array[16, CharRange]]
    classLens*: array[MAX_CCLASS, int32]
    classCount*: int32
    root*: int32
    groupCount*: int32
    insns*: array[MAX_INSNS, Insn]
    insnCount*: int32

  MatchState* = object
    textPtr*: ptr UncheckedArray[uint8]
    textLen*: int32
    patId*: int32
    budget*: int32
    steps*: int32
    capStart*: array[MAX_GROUPS, int32]
    capEnd*: array[MAX_GROUPS, int32]

proc addNode(p: var RegexProgram, n: RegexNode): int32 =
  if p.nodeCount >= MAX_NODES:
    return 0
  let idx = p.nodeCount
  p.nodes[idx] = n
  p.nodeCount += 1
  idx

type
  ParserCtx = object
    pat: ptr UncheckedArray[uint8]
    len: int32
    pos: int32
    prog: ptr RegexProgram

proc parseAlt(ctx: var ParserCtx): int32

proc addDigitClass(ctx: var ParserCtx, neg: bool): int32 =
  let ci = ctx.prog[].classCount
  ctx.prog[].classCount += 1
  ctx.prog[].classes[ci][0] = CharRange(lo: uint8('0'), hi: uint8('9'))
  ctx.prog[].classLens[ci] = 1
  let k = if neg: nkNegClass else: nkClass
  addNode(ctx.prog[], RegexNode(kind: k, classIdx: ci, classLen: 1))

proc addWordClass(ctx: var ParserCtx, neg: bool): int32 =
  let ci = ctx.prog[].classCount
  ctx.prog[].classCount += 1
  ctx.prog[].classes[ci][0] = CharRange(lo: uint8('a'), hi: uint8('z'))
  ctx.prog[].classes[ci][1] = CharRange(lo: uint8('A'), hi: uint8('Z'))
  ctx.prog[].classes[ci][2] = CharRange(lo: uint8('0'), hi: uint8('9'))
  ctx.prog[].classes[ci][3] = CharRange(lo: uint8('_'), hi: uint8('_'))
  ctx.prog[].classLens[ci] = 4
  let k = if neg: nkNegClass else: nkClass
  addNode(ctx.prog[], RegexNode(kind: k, classIdx: ci, classLen: 4))

proc parseCharClass(ctx: var ParserCtx): int32 =
  ctx.pos += 1
  var neg = false
  if ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8('^'):
    neg = true
    ctx.pos += 1
  let ci = ctx.prog[].classCount
  ctx.prog[].classCount += 1
  var rlen: int32 = 0
  while ctx.pos < ctx.len and ctx.pat[ctx.pos] != uint8(']'):
    let c1 = ctx.pat[ctx.pos]
    ctx.pos += 1
    if ctx.pos + 1 < ctx.len and ctx.pat[ctx.pos] == uint8('-') and ctx.pat[ctx.pos + 1] != uint8(']'):
      ctx.pos += 1
      let c2 = ctx.pat[ctx.pos]
      ctx.pos += 1
      if rlen < 16:
        ctx.prog[].classes[ci][rlen] = CharRange(lo: c1, hi: c2)
        rlen += 1
    else:
      if rlen < 16:
        ctx.prog[].classes[ci][rlen] = CharRange(lo: c1, hi: c1)
        rlen += 1
  if ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8(']'):
    ctx.pos += 1
  ctx.prog[].classLens[ci] = rlen
  let k = if neg: nkNegClass else: nkClass
  addNode(ctx.prog[], RegexNode(kind: k, classIdx: ci, classLen: rlen))

proc parseAtom(ctx: var ParserCtx): int32 =
  if ctx.pos >= ctx.len:
    return addNode(ctx.prog[], RegexNode(kind: nkEmpty))
  let c = ctx.pat[ctx.pos]
  if c == uint8('^'):
    ctx.pos += 1
    return addNode(ctx.prog[], RegexNode(kind: nkAnchorStart))
  if c == uint8('$'):
    ctx.pos += 1
    return addNode(ctx.prog[], RegexNode(kind: nkAnchorEnd))
  if c == uint8('.'):
    ctx.pos += 1
    return addNode(ctx.prog[], RegexNode(kind: nkAny))
  if c == uint8('['):
    return parseCharClass(ctx)
  if c == uint8('('):
    ctx.pos += 1
    var gid: int32 = -1
    if ctx.pos + 1 < ctx.len and ctx.pat[ctx.pos] == uint8('?') and ctx.pat[ctx.pos + 1] == uint8(':'):
      ctx.pos += 2
    else:
      ctx.prog[].groupCount += 1
      gid = ctx.prog[].groupCount
    let inner = parseAlt(ctx)
    if ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8(')'):
      ctx.pos += 1
    if gid >= 0:
      return addNode(ctx.prog[], RegexNode(kind: nkGroup, a: inner, groupId: gid))
    return inner
  if c == uint8('\\') and ctx.pos + 1 < ctx.len:
    ctx.pos += 1
    let esc = ctx.pat[ctx.pos]
    ctx.pos += 1
    if esc >= uint8('1') and esc <= uint8('9'):
      return addNode(ctx.prog[], RegexNode(kind: nkBackref, groupId: int32(esc - uint8('0'))))
    if esc == uint8('d'):
      return addDigitClass(ctx, false)
    if esc == uint8('w'):
      return addWordClass(ctx, false)
    return addNode(ctx.prog[], RegexNode(kind: nkLiteral, ch: esc))
  ctx.pos += 1
  addNode(ctx.prog[], RegexNode(kind: nkLiteral, ch: c))

proc parseFactor(ctx: var ParserCtx): int32 =
  var node = parseAtom(ctx)
  while ctx.pos < ctx.len:
    let c = ctx.pat[ctx.pos]
    var minR: int32 = 0
    var maxR: int32 = 0
    if c == uint8('*'):
      minR = 0
      maxR = -1
      ctx.pos += 1
    elif c == uint8('+'):
      minR = 1
      maxR = -1
      ctx.pos += 1
    elif c == uint8('?'):
      minR = 0
      maxR = 1
      ctx.pos += 1
    elif c == uint8('{'):
      ctx.pos += 1
      var v1: int32 = 0
      while ctx.pos < ctx.len and ctx.pat[ctx.pos] >= uint8('0') and ctx.pat[ctx.pos] <= uint8('9'):
        v1 = v1 * 10 + int32(ctx.pat[ctx.pos] - uint8('0'))
        ctx.pos += 1
      minR = v1
      maxR = v1
      if ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8(','):
        ctx.pos += 1
        if ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8('}'):
          maxR = -1
        else:
          var v2: int32 = 0
          while ctx.pos < ctx.len and ctx.pat[ctx.pos] >= uint8('0') and ctx.pat[ctx.pos] <= uint8('9'):
            v2 = v2 * 10 + int32(ctx.pat[ctx.pos] - uint8('0'))
            ctx.pos += 1
          maxR = v2
      if ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8('}'):
        ctx.pos += 1
    else:
      break
    var isLazy = false
    if ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8('?'):
      isLazy = true
      ctx.pos += 1
    node = addNode(ctx.prog[], RegexNode(kind: nkRepeat, a: node, minRep: minR, maxRep: maxR, lazy: isLazy))
  node

proc parseSeq(ctx: var ParserCtx): int32 =
  var cur: int32 = -1
  while ctx.pos < ctx.len:
    let c = ctx.pat[ctx.pos]
    if c == uint8('|') or c == uint8(')'):
      break
    let f = parseFactor(ctx)
    if cur < 0:
      cur = f
    else:
      cur = addNode(ctx.prog[], RegexNode(kind: nkConcat, a: cur, b: f))
  if cur < 0:
    return addNode(ctx.prog[], RegexNode(kind: nkEmpty))
  cur

proc parseAlt(ctx: var ParserCtx): int32 =
  var cur = parseSeq(ctx)
  while ctx.pos < ctx.len and ctx.pat[ctx.pos] == uint8('|'):
    ctx.pos += 1
    let rhs = parseSeq(ctx)
    cur = addNode(ctx.prog[], RegexNode(kind: nkAlt, a: cur, b: rhs))
  cur

proc emitInsn(prog: var RegexProgram, insn: Insn): int32 =
  if prog.insnCount >= MAX_INSNS:
    return prog.insnCount - 1
  let idx = prog.insnCount
  prog.insns[idx] = insn
  prog.insnCount += 1
  idx

proc compileNode(prog: var RegexProgram, nodeId: int32) =
  let n = prog.nodes[nodeId]
  case n.kind
  of nkEmpty:
    discard
  of nkLiteral:
    discard emitInsn(prog, Insn(kind: ikLiteral, ch: n.ch))
  of nkAny:
    discard emitInsn(prog, Insn(kind: ikAny))
  of nkClass:
    discard emitInsn(prog, Insn(kind: ikClass, classIdx: n.classIdx, classLen: n.classLen))
  of nkNegClass:
    discard emitInsn(prog, Insn(kind: ikNegClass, classIdx: n.classIdx, classLen: n.classLen))
  of nkAnchorStart:
    discard emitInsn(prog, Insn(kind: ikAnchorStart))
  of nkAnchorEnd:
    discard emitInsn(prog, Insn(kind: ikAnchorEnd))
  of nkBackref:
    discard emitInsn(prog, Insn(kind: ikBackref, x: n.groupId))
  of nkConcat:
    compileNode(prog, n.a)
    compileNode(prog, n.b)
  of nkAlt:
    let splitIdx = emitInsn(prog, Insn(kind: ikSplit, x: 0, y: 0))
    let leftStart = prog.insnCount
    compileNode(prog, n.a)
    let jmpIdx = emitInsn(prog, Insn(kind: ikJmp, x: 0))
    let rightStart = prog.insnCount
    compileNode(prog, n.b)
    let afterIdx = prog.insnCount
    prog.insns[splitIdx].x = leftStart
    prog.insns[splitIdx].y = rightStart
    prog.insns[jmpIdx].x = afterIdx
  of nkGroup:
    discard emitInsn(prog, Insn(kind: ikSaveStart, x: n.groupId))
    compileNode(prog, n.a)
    discard emitInsn(prog, Insn(kind: ikSaveEnd, x: n.groupId))
  of nkRepeat:
    var i: int32 = 0
    while i < n.minRep:
      compileNode(prog, n.a)
      i += 1
    if n.maxRep < 0:
      let splitIdx = emitInsn(prog, Insn(kind: ikSplit, x: 0, y: 0))
      let bodyStart = prog.insnCount
      compileNode(prog, n.a)
      discard emitInsn(prog, Insn(kind: ikJmp, x: splitIdx))
      let afterIdx = prog.insnCount
      if n.lazy:
        prog.insns[splitIdx].x = afterIdx
        prog.insns[splitIdx].y = bodyStart
      else:
        prog.insns[splitIdx].x = bodyStart
        prog.insns[splitIdx].y = afterIdx
    else:
      let optCount = n.maxRep - n.minRep
      var j: int32 = 0
      while j < optCount:
        let splitIdx = emitInsn(prog, Insn(kind: ikSplit, x: 0, y: 0))
        let bodyStart = prog.insnCount
        compileNode(prog, n.a)
        let afterIdx = prog.insnCount
        if n.lazy:
          prog.insns[splitIdx].x = afterIdx
          prog.insns[splitIdx].y = bodyStart
        else:
          prog.insns[splitIdx].x = bodyStart
          prog.insns[splitIdx].y = afterIdx
        j += 1

proc compileRegex*(pattern: cstring, patLen: int32, prog: var RegexProgram) =
  prog.nodeCount = 0
  prog.classCount = 0
  prog.groupCount = 0
  prog.insnCount = 0
  var ctx = ParserCtx(
    pat: cast[ptr UncheckedArray[uint8]](pattern),
    len: patLen,
    pos: 0,
    prog: addr prog,
  )
  prog.root = parseAlt(ctx)
  compileNode(prog, prog.root)
  discard emitInsn(prog, Insn(kind: ikMatch))

proc matchClass(prog: ptr RegexProgram, ins: Insn, ch: uint8): bool =
  var matched = false
  var i: int32 = 0
  while i < ins.classLen:
    let r = prog[].classes[ins.classIdx][i]
    if ch >= r.lo and ch <= r.hi:
      matched = true
      break
    i += 1
  if ins.kind == ikNegClass: not matched else: matched

proc vmExec(prog: ptr RegexProgram, st: var MatchState, pcIn: int32, posIn: int32): int32 =
  var pc = pcIn
  var pos = posIn
  while true:
    st.steps += 1
    exnCheckBudget(st.steps, st.budget, st.patId)

    let ins = prog[].insns[pc]
    case ins.kind
    of ikMatch:
      return pos
    of ikLiteral:
      if pos >= st.textLen or st.textPtr[pos] != ins.ch:
        return -1
      pos += 1
      pc += 1
    of ikAny:
      if pos >= st.textLen or st.textPtr[pos] == uint8('\n'):
        return -1
      pos += 1
      pc += 1
    of ikClass, ikNegClass:
      if pos >= st.textLen or not matchClass(prog, ins, st.textPtr[pos]):
        return -1
      pos += 1
      pc += 1
    of ikAnchorStart:
      if pos != 0:
        return -1
      pc += 1
    of ikAnchorEnd:
      if pos != st.textLen:
        return -1
      pc += 1
    of ikSaveStart:
      if ins.x >= 0 and ins.x < MAX_GROUPS:
        st.capStart[ins.x] = pos
      pc += 1
    of ikSaveEnd:
      if ins.x >= 0 and ins.x < MAX_GROUPS:
        st.capEnd[ins.x] = pos
      pc += 1
    of ikBackref:
      let gid = ins.x
      if gid <= 0 or gid >= MAX_GROUPS or st.capStart[gid] < 0 or st.capEnd[gid] < st.capStart[gid]:
        return -1
      let gStart = st.capStart[gid]
      let gLen = st.capEnd[gid] - gStart
      if pos + gLen > st.textLen:
        return -1
      var k: int32 = 0
      while k < gLen:
        if st.textPtr[pos + k] != st.textPtr[gStart + k]:
          return -1
        k += 1
      pos += gLen
      pc += 1
    of ikJmp:
      pc = ins.x
    of ikSplit:
      var savedStart = st.capStart
      var savedEnd = st.capEnd
      let res1 = vmExec(prog, st, ins.x, pos)
      if res1 >= 0:
        return res1
      st.capStart = savedStart
      st.capEnd = savedEnd
      pc = ins.y

proc runMatcher*(
  prog: ptr RegexProgram,
  patId: int32,
  text: cstring,
  textLen: int32,
  budget: int32,
  outMatchLen: var int32,
  outGroupsMask: var uint32,
): int32 =
  var st = MatchState(
    textPtr: cast[ptr UncheckedArray[uint8]](text),
    textLen: textLen,
    patId: patId,
    budget: budget,
    steps: 0,
  )
  var startPos: int32 = 0
  let anchored = prog[].insns[0].kind == ikAnchorStart
  while startPos <= textLen:
    var g: int32 = 0
    while g < MAX_GROUPS:
      st.capStart[g] = -1
      st.capEnd[g] = -1
      g += 1
    let endPos = vmExec(prog, st, 0, startPos)
    if endPos >= 0:
      outMatchLen = endPos - startPos
      var mask: uint32 = 0
      var gi: int32 = 1
      while gi <= prog[].groupCount and gi < MAX_GROUPS:
        if st.capStart[gi] >= 0 and st.capEnd[gi] >= st.capStart[gi]:
          mask = mask or (uint32(1) shl gi)
        gi += 1
      outGroupsMask = mask
      return startPos
    if anchored:
      break
    startPos += 1
  outMatchLen = 0
  outGroupsMask = 0
  -1
