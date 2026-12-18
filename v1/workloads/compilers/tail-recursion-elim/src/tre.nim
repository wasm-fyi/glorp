{.push checks: off.}

import ir

proc hasSelfCall*(f: var AstFunc, eid: int32): bool =
  let e = f.exprs[eid]
  case e.kind
  of ekConst, ekParam, ekAcc: false
  of ekSelfCall: true
  of ekBinOp:
    hasSelfCall(f, e.lhs) or hasSelfCall(f, e.rhs)
  of ekIf:
    hasSelfCall(f, e.cond) or hasSelfCall(f, e.thenExpr) or hasSelfCall(f, e.elseExpr)

proc isAssocAccOp*(op: BinOpKind): bool {.inline.} =
  op == boAdd or op == boMul or op == boXor

proc accIdentity*(op: BinOpKind): int64 {.inline.} =
  case op
  of boMul: 1'i64
  else: 0'i64

proc clonePureExpr*(f: var AstFunc, lf: var LoopFunc, eid: int32): int32 =
  let e = f.exprs[eid]
  if lf.numExprs >= MAX_EXPRS: return -1
  case e.kind
  of ekConst, ekParam, ekAcc:
    let id = lf.numExprs
    lf.exprs[id] = e
    lf.numExprs += 1
    id
  of ekBinOp:
    let nl = clonePureExpr(f, lf, e.lhs)
    let nr = clonePureExpr(f, lf, e.rhs)
    let id = lf.numExprs
    lf.exprs[id] = Expr(kind: ekBinOp, op: e.op, lhs: nl, rhs: nr)
    lf.numExprs += 1
    id
  of ekIf:
    let nc = clonePureExpr(f, lf, e.cond)
    let nt = clonePureExpr(f, lf, e.thenExpr)
    let ne = clonePureExpr(f, lf, e.elseExpr)
    let id = lf.numExprs
    lf.exprs[id] = Expr(kind: ekIf, cond: nc, thenExpr: nt, elseExpr: ne)
    lf.numExprs += 1
    id
  of ekSelfCall:
    -1

# Analyze tail positions to detect whether direct TRE or associative-accumulator TRE applies
proc analyzeTail*(f: var AstFunc, eid: int32, usesAcc: var bool, accOp: var BinOpKind): bool =
  let e = f.exprs[eid]
  case e.kind
  of ekConst, ekParam, ekAcc:
    true
  of ekSelfCall:
    for i in 0 ..< e.numArgs:
      if hasSelfCall(f, e.args[i]): return false
    true
  of ekIf:
    if hasSelfCall(f, e.cond): return false
    analyzeTail(f, e.thenExpr, usesAcc, accOp) and analyzeTail(f, e.elseExpr, usesAcc, accOp)
  of ekBinOp:
    let lCall = hasSelfCall(f, e.lhs)
    let rCall = hasSelfCall(f, e.rhs)
    if not lCall and not rCall:
      return true
    if not isAssocAccOp(e.op):
      return false
    if usesAcc and accOp != e.op:
      return false
    usesAcc = true
    accOp = e.op
    if lCall and not rCall:
      return analyzeTail(f, e.lhs, usesAcc, accOp)
    elif rCall and not lCall:
      return analyzeTail(f, e.rhs, usesAcc, accOp)
    else:
      return false

proc allocStmt*(lf: var LoopFunc, s: Stmt): int32 =
  if lf.numStmts >= MAX_STMTS: return -1
  result = lf.numStmts
  lf.stmts[result] = s
  lf.numStmts += 1

proc addLoopBinOp*(lf: var LoopFunc, op: BinOpKind, l, r: int32): int32 =
  if lf.numExprs >= MAX_EXPRS: return -1
  result = lf.numExprs
  lf.exprs[result] = Expr(kind: ekBinOp, op: op, lhs: l, rhs: r)
  lf.numExprs += 1

proc addLoopAcc*(lf: var LoopFunc): int32 =
  if lf.numExprs >= MAX_EXPRS: return -1
  result = lf.numExprs
  lf.exprs[result] = Expr(kind: ekAcc)
  lf.numExprs += 1

# Lower tail expression into LoopFunc statements, optionally carrying an outer pending accumulator expression
proc lowerTailExpr*(f: var AstFunc, lf: var LoopFunc, eid: int32, pendingTerm: int32): (int32, int32) =
  let e = f.exprs[eid]
  case e.kind
  of ekIf:
    let condCopy = clonePureExpr(f, lf, e.cond)
    let ifIdx = allocStmt(lf, Stmt(kind: skIf, cond: condCopy))
    let (ts, tl) = lowerTailExpr(f, lf, e.thenExpr, pendingTerm)
    let (es, el) = lowerTailExpr(f, lf, e.elseExpr, pendingTerm)
    lf.stmts[ifIdx].thenStart = ts
    lf.stmts[ifIdx].thenLen = tl
    lf.stmts[ifIdx].elseStart = es
    lf.stmts[ifIdx].elseLen = el
    (ifIdx, 1'i32)

  of ekSelfCall:
    var st = Stmt(kind: skTailContinue, numArgs: e.numArgs)
    for i in 0 ..< e.numArgs:
      st.newArgs[i] = clonePureExpr(f, lf, e.args[i])
    if pendingTerm >= 0:
      st.hasAccUpdate = true
      st.accOp = lf.accOp
      st.accTermExpr = pendingTerm
      lf.accTailCount += 1
    else:
      st.hasAccUpdate = false
      lf.directTailCount += 1
    let idx = allocStmt(lf, st)
    (idx, 1'i32)

  of ekBinOp:
    let lCall = hasSelfCall(f, e.lhs)
    let rCall = hasSelfCall(f, e.rhs)
    if not lCall and not rCall:
      var valExpr = clonePureExpr(f, lf, eid)
      if pendingTerm >= 0:
        valExpr = addLoopBinOp(lf, lf.accOp, pendingTerm, valExpr)
      if lf.usesAcc:
        let accNode = addLoopAcc(lf)
        valExpr = addLoopBinOp(lf, lf.accOp, accNode, valExpr)
      let idx = allocStmt(lf, Stmt(kind: skReturn, retExpr: valExpr))
      (idx, 1'i32)
    else:
      # Associative-accumulator tail call: fold pure side into pendingTerm
      let pureSide = (if lCall: e.rhs else: e.lhs)
      let recSide = (if lCall: e.lhs else: e.rhs)
      let pureCopy = clonePureExpr(f, lf, pureSide)
      let combined = (if pendingTerm >= 0: addLoopBinOp(lf, e.op, pendingTerm, pureCopy) else: pureCopy)
      lowerTailExpr(f, lf, recSide, combined)

  else:
    var valExpr = clonePureExpr(f, lf, eid)
    if pendingTerm >= 0:
      valExpr = addLoopBinOp(lf, lf.accOp, pendingTerm, valExpr)
    if lf.usesAcc:
      let accNode = addLoopAcc(lf)
      valExpr = addLoopBinOp(lf, lf.accOp, accNode, valExpr)
    let idx = allocStmt(lf, Stmt(kind: skReturn, retExpr: valExpr))
    (idx, 1'i32)

proc eliminateTailRecursion*(f: var AstFunc, lf: var LoopFunc): bool =
  lf.numExprs = 0
  lf.numStmts = 0
  lf.numParams = f.numParams
  lf.usesAcc = false
  lf.accOp = boAdd
  lf.accInit = 0
  lf.directTailCount = 0
  lf.accTailCount = 0

  var usesAcc = false
  var accOp = boAdd
  if not analyzeTail(f, f.root, usesAcc, accOp):
    return false

  lf.usesAcc = usesAcc
  lf.accOp = accOp
  lf.accInit = (if usesAcc: accIdentity(accOp) else: 0'i64)

  let (rs, rl) = lowerTailExpr(f, lf, f.root, -1)
  if rs < 0: return false
  lf.rootStart = rs
  lf.rootLen = rl
  (lf.directTailCount + lf.accTailCount) > 0
