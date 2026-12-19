import makefile_model

const
  LINE_BUF_CAP = 8192
  EXP_BUF_CAP = 8192
  COND_MAX = 16

type
  CondFrame = object
    parentActive: bool
    branchTaken: bool
    curActive: bool

  Scratch = object
    lineBuf: array[LINE_BUF_CAP, uint8]
    expBuf: array[EXP_BUF_CAP, uint8]
    tmpBuf: array[EXP_BUF_CAP, uint8]
    condStack: array[COND_MAX, CondFrame]
    condTop: int32

var gScratch: Scratch

proc isWs(c: uint8): bool {.inline.} =
  c == uint8(' ') or c == uint8('\t')

proc trimSlice(buf: ptr UncheckedArray[uint8], s, e: uint32): tuple[s, e: uint32] =
  var a = s
  var b = e
  while a < b and isWs(buf[a]): inc a
  while b > a and isWs(buf[b - 1]): dec b
  (a, b)

proc findVar(st: MakefileState, name: ptr UncheckedArray[uint8], nlen: uint32): int32 =
  for i in countdown(int32(st.varCount) - 1, 0):
    if st.vars[i].active and spanBytesEq(st, st.vars[i].name, cast[ptr uint8](name), nlen):
      return i
  -1

proc setVar(st: var MakefileState, nameSp: Span, valSp: Span, flavor: VarFlavor) =
  let idx = findVar(st, cast[ptr UncheckedArray[uint8]](addr st.pool[nameSp.off]), nameSp.len)
  if flavor == vfCond and idx >= 0:
    return
  if flavor == vfAppend and idx >= 0:
    let oldVal = st.vars[idx].val
    let newLen = oldVal.len + (if oldVal.len > 0 and valSp.len > 0: 1'u32 else: 0'u32) + valSp.len
    if st.poolLen + newLen <= uint32(MAX_POOL):
      let off = st.poolLen
      for k in 0'u32 ..< oldVal.len:
        st.pool[st.poolLen] = st.pool[oldVal.off + k]
        st.poolLen += 1'u32
      if oldVal.len > 0 and valSp.len > 0:
        st.pool[st.poolLen] = uint8(' ')
        st.poolLen += 1'u32
      for k in 0'u32 ..< valSp.len:
        st.pool[st.poolLen] = st.pool[valSp.off + k]
        st.poolLen += 1'u32
      st.vars[idx].val = Span(off: off, len: st.poolLen - off)
    return
  if idx >= 0:
    st.vars[idx].val = valSp
    st.vars[idx].flavor = flavor
    return
  if st.varCount < uint32(MAX_VARS):
    st.vars[st.varCount] = VarEntry(name: nameSp, val: valSp, flavor: flavor, active: true)
    st.varCount += 1'u32

proc matchPattern*(pat: ptr UncheckedArray[uint8], plen: uint32,
                   text: ptr UncheckedArray[uint8], tlen: uint32,
                   stemOut: ptr UncheckedArray[uint8], stemLen: var uint32): bool =
  var pctPos = -1
  for i in 0'u32 ..< plen:
    if pat[i] == uint8('%'):
      pctPos = int(i)
      break
  if pctPos < 0:
    stemLen = 0'u32
    if plen != tlen: return false
    for i in 0'u32 ..< plen:
      if pat[i] != text[i]: return false
    return true
  let prefixLen = uint32(pctPos)
  let suffixLen = plen - prefixLen - 1'u32
  if tlen < prefixLen + suffixLen: return false
  for i in 0'u32 ..< prefixLen:
    if pat[i] != text[i]: return false
  for i in 0'u32 ..< suffixLen:
    if pat[prefixLen + 1'u32 + i] != text[tlen - suffixLen + i]: return false
  let sLen = tlen - prefixLen - suffixLen
  for i in 0'u32 ..< sLen:
    stemOut[i] = text[prefixLen + i]
  stemLen = sLen
  true

proc expandText*(st: var MakefileState, src: ptr UncheckedArray[uint8], slen: uint32,
                 dst: ptr UncheckedArray[uint8], dstCap: uint32,
                 autoTarget, autoFirstDep, autoAllDeps, autoStem: Span,
                 depth: int32): uint32

proc emitSpan(st: MakefileState, sp: Span, dst: ptr UncheckedArray[uint8], pos: var uint32, cap: uint32) =
  for i in 0'u32 ..< sp.len:
    if pos < cap:
      dst[pos] = st.pool[sp.off + i]
      pos += 1'u32

proc bytesEqLit(p: ptr UncheckedArray[uint8], n: uint32, lit: string): bool =
  if n != uint32(lit.len): return false
  for i in 0'u32 ..< n:
    if p[i] != uint8(ord(lit[int(i)])): return false
  true

proc evalBuiltinFunc(st: var MakefileState, fname: ptr UncheckedArray[uint8], flen: uint32,
                     args: ptr UncheckedArray[uint8], alen: uint32,
                     dst: ptr UncheckedArray[uint8], pos: var uint32, cap: uint32,
                     autoTarget, autoFirstDep, autoAllDeps, autoStem: Span,
                     depth: int32): bool =
  # Split comma-separated args (respecting nested parens)
  var argStarts: array[4, uint32]
  var argEnds: array[4, uint32]
  var argc = 0
  var curStart = 0'u32
  var paren = 0
  for i in 0'u32 ..< alen:
    let c = args[i]
    if c == uint8('(') or c == uint8('{'): inc paren
    elif c == uint8(')') or c == uint8('}'):
      if paren > 0: dec paren
    elif c == uint8(',') and paren == 0 and argc < 3:
      argStarts[argc] = curStart
      argEnds[argc] = i
      inc argc
      curStart = i + 1'u32
  argStarts[argc] = curStart
  argEnds[argc] = alen
  inc argc

  if bytesEqLit(fname, flen, "patsubst") and argc == 3:
    var patBuf, repBuf, txtBuf: array[1024, uint8]
    let pLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[0]]),
                          argEnds[0] - argStarts[0], cast[ptr UncheckedArray[uint8]](addr patBuf[0]), 1024'u32,
                          autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    let rLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[1]]),
                          argEnds[1] - argStarts[1], cast[ptr UncheckedArray[uint8]](addr repBuf[0]), 1024'u32,
                          autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    let tLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[2]]),
                          argEnds[2] - argStarts[2], cast[ptr UncheckedArray[uint8]](addr txtBuf[0]), 2048'u32,
                          autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    var i = 0'u32
    var first = true
    var stemBuf: array[256, uint8]
    while i < tLen:
      while i < tLen and isWs(txtBuf[i]): inc i
      if i >= tLen: break
      let ws = i
      while i < tLen and not isWs(txtBuf[i]): inc i
      let wlen = i - ws
      if not first and pos < cap:
        dst[pos] = uint8(' ')
        inc pos
      first = false
      var sLen = 0'u32
      if matchPattern(cast[ptr UncheckedArray[uint8]](addr patBuf[0]), pLen,
                      cast[ptr UncheckedArray[uint8]](addr txtBuf[ws]), wlen,
                      cast[ptr UncheckedArray[uint8]](addr stemBuf[0]), sLen):
        for k in 0'u32 ..< rLen:
          if repBuf[k] == uint8('%'):
            for m in 0'u32 ..< sLen:
              if pos < cap: dst[pos] = stemBuf[m]; inc pos
          else:
            if pos < cap: dst[pos] = repBuf[k]; inc pos
      else:
        for k in 0'u32 ..< wlen:
          if pos < cap: dst[pos] = txtBuf[ws + k]; inc pos
    return true

  if bytesEqLit(fname, flen, "addprefix") and argc == 2:
    var pfxBuf, txtBuf: array[1024, uint8]
    let pLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[0]]),
                          argEnds[0] - argStarts[0], cast[ptr UncheckedArray[uint8]](addr pfxBuf[0]), 512'u32,
                          autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    let tLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[1]]),
                          argEnds[1] - argStarts[1], cast[ptr UncheckedArray[uint8]](addr txtBuf[0]), 1024'u32,
                          autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    var i = 0'u32
    var first = true
    while i < tLen:
      while i < tLen and isWs(txtBuf[i]): inc i
      if i >= tLen: break
      let ws = i
      while i < tLen and not isWs(txtBuf[i]): inc i
      if not first and pos < cap: dst[pos] = uint8(' '); inc pos
      first = false
      for k in 0'u32 ..< pLen:
        if pos < cap: dst[pos] = pfxBuf[k]; inc pos
      for k in ws ..< i:
        if pos < cap: dst[pos] = txtBuf[k]; inc pos
    return true

  if bytesEqLit(fname, flen, "subst") and argc == 3:
    var fromBuf, toBuf, txtBuf: array[1024, uint8]
    let fLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[0]]),
                          argEnds[0] - argStarts[0], cast[ptr UncheckedArray[uint8]](addr fromBuf[0]), 256'u32,
                          autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    let toLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[1]]),
                           argEnds[1] - argStarts[1], cast[ptr UncheckedArray[uint8]](addr toBuf[0]), 256'u32,
                           autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    let tLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr args[argStarts[2]]),
                          argEnds[2] - argStarts[2], cast[ptr UncheckedArray[uint8]](addr txtBuf[0]), 1024'u32,
                          autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
    var i = 0'u32
    while i < tLen:
      var matched = fLen > 0'u32 and i + fLen <= tLen
      if matched:
        for k in 0'u32 ..< fLen:
          if txtBuf[i + k] != fromBuf[k]:
            matched = false
            break
      if matched:
        for k in 0'u32 ..< toLen:
          if pos < cap: dst[pos] = toBuf[k]; inc pos
        i += fLen
      else:
        if pos < cap: dst[pos] = txtBuf[i]; inc pos
        inc i
    return true

  false

proc expandText*(st: var MakefileState, src: ptr UncheckedArray[uint8], slen: uint32,
                 dst: ptr UncheckedArray[uint8], dstCap: uint32,
                 autoTarget, autoFirstDep, autoAllDeps, autoStem: Span,
                 depth: int32): uint32 =
  if depth > 10:
    return 0'u32
  var i = 0'u32
  var pos = 0'u32
  while i < slen:
    if src[i] == uint8('$') and i + 1'u32 < slen:
      let nxt = src[i + 1'u32]
      if nxt == uint8('$'):
        if pos < dstCap: dst[pos] = uint8('$'); inc pos
        i += 2'u32
        continue
      if nxt == uint8('@'):
        emitSpan(st, autoTarget, dst, pos, dstCap); st.varExpansions += 1'u32; i += 2'u32; continue
      if nxt == uint8('<'):
        emitSpan(st, autoFirstDep, dst, pos, dstCap); st.varExpansions += 1'u32; i += 2'u32; continue
      if nxt == uint8('^') or nxt == uint8('+'):
        emitSpan(st, autoAllDeps, dst, pos, dstCap); st.varExpansions += 1'u32; i += 2'u32; continue
      if nxt == uint8('*'):
        emitSpan(st, autoStem, dst, pos, dstCap); st.varExpansions += 1'u32; i += 2'u32; continue
      if nxt == uint8('(') or nxt == uint8('{'):
        let openCh = nxt
        let closeCh = if openCh == uint8('('): uint8(')') else: uint8('}')
        var d = 1
        var j = i + 2'u32
        var spacePos = -1
        while j < slen and d > 0:
          if src[j] == openCh: inc d
          elif src[j] == closeCh: dec d
          elif isWs(src[j]) and d == 1 and spacePos < 0:
            spacePos = int(j)
          if d > 0: inc j
        if d == 0:
          st.varExpansions += 1'u32
          if spacePos >= 0:
            let fname = cast[ptr UncheckedArray[uint8]](addr src[i + 2'u32])
            let flen = uint32(spacePos) - (i + 2'u32)
            var aStart = uint32(spacePos + 1)
            while aStart < j and isWs(src[aStart]): inc aStart
            if evalBuiltinFunc(st, fname, flen, cast[ptr UncheckedArray[uint8]](addr src[aStart]), j - aStart,
                               dst, pos, dstCap, autoTarget, autoFirstDep, autoAllDeps, autoStem, depth):
              i = j + 1'u32
              continue
          # Normal variable lookup $(VAR)
          let vname = cast[ptr UncheckedArray[uint8]](addr src[i + 2'u32])
          let vlen = j - (i + 2'u32)
          let vidx = findVar(st, vname, vlen)
          if vidx >= 0:
            let vsp = st.vars[vidx].val
            if vsp.len > 0'u32:
              pos += expandText(st, cast[ptr UncheckedArray[uint8]](addr st.pool[vsp.off]), vsp.len,
                                cast[ptr UncheckedArray[uint8]](addr dst[pos]), dstCap - pos,
                                autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
          i = j + 1'u32
          continue
      else:
        # Single-char var $X
        let vidx = findVar(st, cast[ptr UncheckedArray[uint8]](addr src[i + 1'u32]), 1'u32)
        if vidx >= 0:
          let vsp = st.vars[vidx].val
          if vsp.len > 0'u32:
            pos += expandText(st, cast[ptr UncheckedArray[uint8]](addr st.pool[vsp.off]), vsp.len,
                              cast[ptr UncheckedArray[uint8]](addr dst[pos]), dstCap - pos,
                              autoTarget, autoFirstDep, autoAllDeps, autoStem, depth + 1)
        st.varExpansions += 1'u32
        i += 2'u32
        continue
    if pos < dstCap:
      dst[pos] = src[i]
      inc pos
    inc i
  pos

proc condIsActive(): bool {.inline.} =
  if gScratch.condTop == 0: return true
  gScratch.condStack[gScratch.condTop - 1].curActive

proc stripComment(buf: ptr UncheckedArray[uint8], len: uint32): uint32 =
  var i = 0'u32
  while i < len:
    if buf[i] == uint8('#'):
      if i == 0 or buf[i - 1] != uint8('\\'):
        return i
    inc i
  len

proc startsWithLit(buf: ptr UncheckedArray[uint8], s, e: uint32, lit: string): bool =
  if e - s < uint32(lit.len): return false
  for i in 0 ..< lit.len:
    if buf[s + uint32(i)] != uint8(ord(lit[i])): return false
  true

proc parseCondEq(st: var MakefileState, buf: ptr UncheckedArray[uint8], s, e: uint32): bool =
  let (a, b) = trimSlice(buf, s, e)
  if b <= a: return false
  var lhsS, lhsE, rhsS, rhsE: uint32
  if buf[a] == uint8('(') and buf[b - 1] == uint8(')'):
    var comma = -1
    var paren = 0
    for k in (a + 1) ..< (b - 1):
      if buf[k] == uint8('('): inc paren
      elif buf[k] == uint8(')'): dec paren
      elif buf[k] == uint8(',') and paren == 0:
        comma = int(k)
        break
    if comma < 0: return false
    (lhsS, lhsE) = trimSlice(buf, a + 1, uint32(comma))
    (rhsS, rhsE) = trimSlice(buf, uint32(comma) + 1, b - 1)
  else:
    return false
  let emptySpan = Span(off: 0, len: 0)
  let lLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr buf[lhsS]), lhsE - lhsS,
                        cast[ptr UncheckedArray[uint8]](addr gScratch.expBuf[0]), 2048'u32,
                        emptySpan, emptySpan, emptySpan, emptySpan, 0)
  let rLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr buf[rhsS]), rhsE - rhsS,
                        cast[ptr UncheckedArray[uint8]](addr gScratch.tmpBuf[0]), 2048'u32,
                        emptySpan, emptySpan, emptySpan, emptySpan, 0)
  if lLen != rLen: return false
  for i in 0'u32 ..< lLen:
    if gScratch.expBuf[i] != gScratch.tmpBuf[i]: return false
  true

proc parseMakefileBuf*(st: var MakefileState, sptr: ptr UncheckedArray[uint8], n: uint32) =
  resetState(st)
  gScratch.condTop = 0
  var pos = 0'u32
  let emptySpan = Span(off: 0, len: 0)

  while pos < n:
    # Read one logical line (joining '\' + newline continuations)
    var lineLen = 0'u32
    let startsWithTab = (pos < n and sptr[pos] == uint8('\t'))
    while pos < n:
      let rawStart = pos
      while pos < n and sptr[pos] != uint8('\n'):
        inc pos
      var rawEnd = pos
      if rawEnd > rawStart and sptr[rawEnd - 1] == uint8('\r'):
        dec rawEnd
      if pos < n and sptr[pos] == uint8('\n'):
        inc pos
      let hasCont = (rawEnd > rawStart and sptr[rawEnd - 1] == uint8('\\'))
      if hasCont:
        dec rawEnd
      var copyStart = rawStart
      if lineLen > 0 and not startsWithTab:
        while copyStart < rawEnd and isWs(sptr[copyStart]):
          inc copyStart
        if lineLen < uint32(LINE_BUF_CAP):
          gScratch.lineBuf[lineLen] = uint8(' ')
          inc lineLen
      for k in copyStart ..< rawEnd:
        if lineLen < uint32(LINE_BUF_CAP):
          gScratch.lineBuf[lineLen] = sptr[k]
          inc lineLen
      if not hasCont:
        break

    st.logicalLines += 1'u32
    let lbuf = cast[ptr UncheckedArray[uint8]](addr gScratch.lineBuf[0])

    # Tab-indented recipe line belongs to last active rule
    if startsWithTab and st.lastRule >= 0 and condIsActive():
      let (rs, re) = trimSlice(lbuf, 1'u32, lineLen)
      if re > rs:
        var rIdx = st.lastRule
        let rc = st.rules[rIdx].recipeCount
        if int(rc) < MAX_RECIPES:
          st.rules[rIdx].recipes[rc] = pushBytes(st, addr lbuf[rs], re - rs)
          st.rules[rIdx].recipeCount = rc + 1'u8
          st.tabRecipes += 1'u32
      continue

    let effLen = stripComment(lbuf, lineLen)
    let (ts, te) = trimSlice(lbuf, 0'u32, effLen)
    if te <= ts:
      continue

    # Conditional directives
    if startsWithLit(lbuf, ts, te, "ifeq") and (te - ts == 4 or isWs(lbuf[ts + 4]) or lbuf[ts + 4] == uint8('(')):
      let parent = condIsActive()
      let ok = parent and parseCondEq(st, lbuf, ts + 4, te)
      if gScratch.condTop < COND_MAX:
        gScratch.condStack[gScratch.condTop] = CondFrame(parentActive: parent, branchTaken: ok, curActive: ok)
        inc gScratch.condTop
      st.lastRule = -1
      continue
    if startsWithLit(lbuf, ts, te, "ifneq") and (te - ts == 5 or isWs(lbuf[ts + 5]) or lbuf[ts + 5] == uint8('(')):
      let parent = condIsActive()
      let ok = parent and (not parseCondEq(st, lbuf, ts + 5, te))
      if gScratch.condTop < COND_MAX:
        gScratch.condStack[gScratch.condTop] = CondFrame(parentActive: parent, branchTaken: ok, curActive: ok)
        inc gScratch.condTop
      st.lastRule = -1
      continue
    if startsWithLit(lbuf, ts, te, "else") and (te - ts == 4):
      if gScratch.condTop > 0:
        var f = addr gScratch.condStack[gScratch.condTop - 1]
        f.curActive = f.parentActive and (not f.branchTaken)
        f.branchTaken = true
      continue
    if startsWithLit(lbuf, ts, te, "endif") and (te - ts == 5):
      if gScratch.condTop > 0:
        dec gScratch.condTop
      continue

    if not condIsActive():
      continue

    # Detect assignment (=, :=, ::=, ?=, +=) before any unquoted ':'
    var eqPos = -1
    var colonPos = -1
    for k in ts ..< te:
      if lbuf[k] == uint8('=') and eqPos < 0:
        eqPos = int(k)
      elif lbuf[k] == uint8(':') and colonPos < 0:
        if k + 1 < te and lbuf[k + 1] == uint8('='):
          eqPos = int(k) + 1
          break
        elif k + 2 < te and lbuf[k + 1] == uint8(':') and lbuf[k + 2] == uint8('='):
          eqPos = int(k) + 2
          break
        else:
          colonPos = int(k)

    if eqPos >= 0 and (colonPos < 0 or eqPos < colonPos):
      st.lastRule = -1
      var flavor = vfRecursive
      var nameEnd = uint32(eqPos)
      if uint32(eqPos) >= ts + 2'u32 and lbuf[eqPos - 1] == uint8(':') and lbuf[eqPos - 2] == uint8(':'):
        flavor = vfSimple; nameEnd = uint32(eqPos - 2)
      elif uint32(eqPos) >= ts + 1'u32 and lbuf[eqPos - 1] == uint8(':'):
        flavor = vfSimple; nameEnd = uint32(eqPos - 1)
      elif uint32(eqPos) >= ts + 1'u32 and lbuf[eqPos - 1] == uint8('?'):
        flavor = vfCond; nameEnd = uint32(eqPos - 1)
      elif uint32(eqPos) >= ts + 1'u32 and lbuf[eqPos - 1] == uint8('+'):
        flavor = vfAppend; nameEnd = uint32(eqPos - 1)

      let (ns, ne) = trimSlice(lbuf, ts, nameEnd)
      let (vs, ve) = trimSlice(lbuf, uint32(eqPos) + 1'u32, te)
      let nameSp = pushBytes(st, addr lbuf[ns], ne - ns)
      var valSp: Span
      if flavor == vfSimple:
        let elen = expandText(st, cast[ptr UncheckedArray[uint8]](addr lbuf[vs]), ve - vs,
                              cast[ptr UncheckedArray[uint8]](addr gScratch.expBuf[0]), uint32(EXP_BUF_CAP),
                              emptySpan, emptySpan, emptySpan, emptySpan, 0)
        valSp = pushBytes(st, addr gScratch.expBuf[0], elen)
      else:
        valSp = pushBytes(st, addr lbuf[vs], ve - vs)
      setVar(st, nameSp, valSp, flavor)
      continue

    # Rule line: targets : prereqs [| order-prereqs] [; inline-recipe]
    if colonPos > int(ts):
      let (tgtsS, tgtsE) = trimSlice(lbuf, ts, uint32(colonPos))
      var rhsStart = uint32(colonPos) + 1'u32
      if rhsStart < te and lbuf[rhsStart] == uint8(':'): inc rhsStart

      # Expand both sides of rule header
      let tExpLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr lbuf[tgtsS]), tgtsE - tgtsS,
                               cast[ptr UncheckedArray[uint8]](addr gScratch.tmpBuf[0]), uint32(EXP_BUF_CAP),
                               emptySpan, emptySpan, emptySpan, emptySpan, 0)

      # Split inline ';' recipe before expanding prereqs
      var semiPos = te
      for k in rhsStart ..< te:
        if lbuf[k] == uint8(';'):
          semiPos = k
          break
      let rExpLen = expandText(st, cast[ptr UncheckedArray[uint8]](addr lbuf[rhsStart]), semiPos - rhsStart,
                               cast[ptr UncheckedArray[uint8]](addr gScratch.expBuf[0]), uint32(EXP_BUF_CAP),
                               emptySpan, emptySpan, emptySpan, emptySpan, 0)

      let isPhonyRule = (tExpLen == 6'u32 and bytesEqLit(cast[ptr UncheckedArray[uint8]](addr gScratch.tmpBuf[0]), 6'u32, ".PHONY"))

      if isPhonyRule:
        var pi = 0'u32
        while pi < rExpLen:
          while pi < rExpLen and isWs(gScratch.expBuf[pi]): inc pi
          let ps = pi
          while pi < rExpLen and not isWs(gScratch.expBuf[pi]): inc pi
          if pi > ps:
            for ri in 0'u32 ..< st.ruleCount:
              if spanBytesEq(st, st.rules[ri].target, addr gScratch.expBuf[ps], pi - ps):
                st.rules[ri].isPhony = true
        st.lastRule = -1
        continue

      # Parse prereqs and order-only prereqs ('|')
      var deps: array[MAX_RULE_DEPS, Span]
      var depCnt: uint8 = 0
      var odeps: array[8, Span]
      var odepCnt: uint8 = 0
      var inOrder = false
      var pi = 0'u32
      while pi < rExpLen:
        while pi < rExpLen and isWs(gScratch.expBuf[pi]): inc pi
        if pi >= rExpLen: break
        let ps = pi
        while pi < rExpLen and not isWs(gScratch.expBuf[pi]): inc pi
        if pi - ps == 1'u32 and gScratch.expBuf[ps] == uint8('|'):
          inOrder = true
        else:
          let sp = pushBytes(st, addr gScratch.expBuf[ps], pi - ps)
          if inOrder:
            if int(odepCnt) < 8:
              odeps[odepCnt] = sp
              inc odepCnt
          else:
            if int(depCnt) < MAX_RULE_DEPS:
              deps[depCnt] = sp
              inc depCnt

      # Create one rule per target word
      var ti = 0'u32
      while ti < tExpLen:
        while ti < tExpLen and isWs(gScratch.tmpBuf[ti]): inc ti
        if ti >= tExpLen: break
        let tgs = ti
        while ti < tExpLen and not isWs(gScratch.tmpBuf[ti]): inc ti
        if st.ruleCount < uint32(MAX_RULES):
          var r: RuleEntry
          r.target = pushBytes(st, addr gScratch.tmpBuf[tgs], ti - tgs)
          r.depCount = depCnt
          for d in 0 ..< int(depCnt): r.deps[d] = deps[d]
          r.orderDepCount = odepCnt
          for d in 0 ..< int(odepCnt): r.orderDeps[d] = odeps[d]
          r.isPattern = false
          for k in tgs ..< ti:
            if gScratch.tmpBuf[k] == uint8('%'):
              r.isPattern = true
              break
          if semiPos < te:
            let (isS, isE) = trimSlice(lbuf, semiPos + 1, te)
            if isE > isS:
              r.recipes[0] = pushBytes(st, addr lbuf[isS], isE - isS)
              r.recipeCount = 1'u8
          let rIdx = int32(st.ruleCount)
          st.rules[rIdx] = r
          st.ruleCount += 1'u32
          if st.defaultGoal < 0 and not r.isPattern and st.pool[r.target.off] != uint8('.'):
            st.defaultGoal = rIdx
          st.lastRule = rIdx

proc parseMakefile*(st: var MakefileState, src: string) =
  if src.len == 0:
    resetState(st)
    return
  parseMakefileBuf(st, cast[ptr UncheckedArray[uint8]](unsafeAddr src[0]), uint32(src.len))
