{.push checks: off.}

const
  MAX_EXPRS* = 256
  MAX_STMTS* = 256
  MAX_PARAMS* = 4

type
  BinOpKind* = enum
    boAdd, boSub, boMul, boXor, boMod, boAnd, boShr, boEq, boLe, boLt

  ExprKind* = enum
    ekConst
    ekParam
    ekAcc
    ekBinOp
    ekIf
    ekSelfCall

  Expr* = object
    kind*: ExprKind
    imm*: int64
    paramIdx*: int32
    op*: BinOpKind
    lhs*: int32
    rhs*: int32
    cond*: int32
    thenExpr*: int32
    elseExpr*: int32
    args*: array[MAX_PARAMS, int32]
    numArgs*: int32

  AstFunc* = object
    exprs*: array[MAX_EXPRS, Expr]
    numExprs*: int32
    numParams*: int32
    root*: int32

  StmtKind* = enum
    skIf
    skReturn
    skTailContinue

  Stmt* = object
    kind*: StmtKind
    cond*: int32
    thenStart*: int32
    thenLen*: int32
    elseStart*: int32
    elseLen*: int32
    retExpr*: int32
    hasAccUpdate*: bool
    accOp*: BinOpKind
    accTermExpr*: int32
    newArgs*: array[MAX_PARAMS, int32]
    numArgs*: int32

  LoopFunc* = object
    exprs*: array[MAX_EXPRS, Expr]
    numExprs*: int32
    stmts*: array[MAX_STMTS, Stmt]
    numStmts*: int32
    numParams*: int32
    rootStart*: int32
    rootLen*: int32
    usesAcc*: bool
    accOp*: BinOpKind
    accInit*: int64
    directTailCount*: int32
    accTailCount*: int32

proc initAstFunc*(f: var AstFunc, nParams: int32) =
  f.numExprs = 0
  f.numParams = nParams
  f.root = -1

proc addExpr*(f: var AstFunc, e: Expr): int32 =
  if f.numExprs >= MAX_EXPRS: return -1
  result = f.numExprs
  f.exprs[result] = e
  f.numExprs += 1

proc eConst*(f: var AstFunc, v: int64): int32 =
  addExpr(f, Expr(kind: ekConst, imm: v))

proc eParam*(f: var AstFunc, idx: int32): int32 =
  addExpr(f, Expr(kind: ekParam, paramIdx: idx))

proc eBin*(f: var AstFunc, op: BinOpKind, l, r: int32): int32 =
  addExpr(f, Expr(kind: ekBinOp, op: op, lhs: l, rhs: r))

proc eIf*(f: var AstFunc, c, t, e: int32): int32 =
  addExpr(f, Expr(kind: ekIf, cond: c, thenExpr: t, elseExpr: e))

proc eCall1*(f: var AstFunc, a0: int32): int32 =
  var ex = Expr(kind: ekSelfCall, numArgs: 1)
  ex.args[0] = a0
  addExpr(f, ex)

proc eCall2*(f: var AstFunc, a0, a1: int32): int32 =
  var ex = Expr(kind: ekSelfCall, numArgs: 2)
  ex.args[0] = a0
  ex.args[1] = a1
  addExpr(f, ex)

proc eCall3*(f: var AstFunc, a0, a1, a2: int32): int32 =
  var ex = Expr(kind: ekSelfCall, numArgs: 3)
  ex.args[0] = a0
  ex.args[1] = a1
  ex.args[2] = a2
  addExpr(f, ex)

proc eCall4*(f: var AstFunc, a0, a1, a2, a3: int32): int32 =
  var ex = Expr(kind: ekSelfCall, numArgs: 4)
  ex.args[0] = a0
  ex.args[1] = a1
  ex.args[2] = a2
  ex.args[3] = a3
  addExpr(f, ex)

proc evalBin*(op: BinOpKind, a, b: int64): int64 {.inline.} =
  case op
  of boAdd: a + b
  of boSub: a - b
  of boMul: a * b
  of boXor: a xor b
  of boMod:
    if b == 0: 0'i64 else: a mod b
  of boAnd: a and b
  of boShr: a shr (b and 63)
  of boEq: (if a == b: 1'i64 else: 0'i64)
  of boLe: (if a <= b: 1'i64 else: 0'i64)
  of boLt: (if a < b: 1'i64 else: 0'i64)

proc evalAstRec*(f: var AstFunc, eid: int32, params: array[MAX_PARAMS, int64],
                 depth: int32, maxDepth: var int32, calls: var int32): int64 =
  if depth > maxDepth: maxDepth = depth
  if depth > 512: return 0
  let e = addr f.exprs[eid]
  case e[].kind
  of ekConst: e[].imm
  of ekParam: params[e[].paramIdx]
  of ekAcc: 0'i64
  of ekBinOp:
    let lv = evalAstRec(f, e[].lhs, params, depth, maxDepth, calls)
    let rv = evalAstRec(f, e[].rhs, params, depth, maxDepth, calls)
    evalBin(e[].op, lv, rv)
  of ekIf:
    let cv = evalAstRec(f, e[].cond, params, depth, maxDepth, calls)
    if cv != 0:
      evalAstRec(f, e[].thenExpr, params, depth, maxDepth, calls)
    else:
      evalAstRec(f, e[].elseExpr, params, depth, maxDepth, calls)
  of ekSelfCall:
    calls += 1
    var nextParams: array[MAX_PARAMS, int64]
    for i in 0 ..< e[].numArgs:
      nextParams[i] = evalAstRec(f, e[].args[i], params, depth + 1, maxDepth, calls)
    evalAstRec(f, f.root, nextParams, depth + 1, maxDepth, calls)

proc evalLoopExpr*(lf: var LoopFunc, eid: int32, params: array[MAX_PARAMS, int64], acc: int64): int64 =
  let e = lf.exprs[eid]
  case e.kind
  of ekConst: e.imm
  of ekParam: params[e.paramIdx]
  of ekAcc: acc
  of ekBinOp:
    let lv = evalLoopExpr(lf, e.lhs, params, acc)
    let rv = evalLoopExpr(lf, e.rhs, params, acc)
    evalBin(e.op, lv, rv)
  of ekIf:
    let cv = evalLoopExpr(lf, e.cond, params, acc)
    if cv != 0:
      evalLoopExpr(lf, e.thenExpr, params, acc)
    else:
      evalLoopExpr(lf, e.elseExpr, params, acc)
  of ekSelfCall: 0'i64

proc evalLoop*(lf: var LoopFunc, initParams: array[MAX_PARAMS, int64], iters: var int32): int64 =
  var params = initParams
  var acc = lf.accInit
  iters = 0

  while iters < 2048:
    iters += 1
    var blockStart = lf.rootStart
    var blockLen = lf.rootLen
    var didContinue = false
    var returned = false
    var retVal: int64 = 0

    # Descend statement blocks iteratively until skReturn or skTailContinue
    while blockLen > 0:
      let st = lf.stmts[blockStart]
      case st.kind
      of skIf:
        let cv = evalLoopExpr(lf, st.cond, params, acc)
        if cv != 0:
          blockStart = st.thenStart
          blockLen = st.thenLen
        else:
          blockStart = st.elseStart
          blockLen = st.elseLen
      of skReturn:
        retVal = evalLoopExpr(lf, st.retExpr, params, acc)
        returned = true
        break
      of skTailContinue:
        if st.hasAccUpdate:
          let termVal = evalLoopExpr(lf, st.accTermExpr, params, acc)
          acc = evalBin(st.accOp, acc, termVal)
        var nextParams: array[MAX_PARAMS, int64]
        for i in 0 ..< st.numArgs:
          nextParams[i] = evalLoopExpr(lf, st.newArgs[i], params, acc)
        for i in 0 ..< st.numArgs:
          params[i] = nextParams[i]
        didContinue = true
        break

    if returned:
      return retVal
    if not didContinue:
      break

  0'i64
