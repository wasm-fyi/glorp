{.push checks: off.}

const
  MAX_SEXPRS* = 1024
  MAX_AEXPRS* = 2048
  MAX_CEXPRS* = 2048
  MAX_ATOMS*  = 2048

type
  PrimOp* = enum
    opAdd, opSub, opMul, opEq, opLt

  SKind* = enum
    skLit, skVar, skPrim, skIf, skLet, skLetRec, skLam, skApp

  SExpr* = object
    kind*: SKind
    op*: PrimOp
    varId*: int32
    paramId*: int32
    imm*: int64
    a*, b*, c*: int32

  AAtomKind* = enum
    akLit, akVar

  AAtom* = object
    kind*: AAtomKind
    val*: int64 # imm if akLit, varId if akVar

  AKind* = enum
    anHalt,
    anLetAtom,
    anLetPrim,
    anLetApp,
    anLetLam,
    anLetRec,
    anLetIf,
    anTailIf,
    anTailApp,
    anTailPrim

  AExpr* = object
    kind*: AKind
    op*: PrimOp
    dst*: int32
    param*: int32
    atom1*, atom2*: AAtom
    sub1*, sub2*, body*: int32

  CAtomKind* = enum
    cakLit, cakVar, cakLam, cakContLam

  CAtom* = object
    kind*: CAtomKind
    imm*: int64
    varId*: int32
    param*: int32
    kParam*: int32
    body*: int32

  CKind* = enum
    ckHalt,
    ckLetPrim,
    ckLetLam,
    ckLetRec,
    ckIf,
    ckAppFn,
    ckAppCont

  CExpr* = object
    kind*: CKind
    op*: PrimOp
    dst*: int32
    param*: int32
    kParam*: int32
    a1*, a2*, a3*: int32 # indices into cAtoms
    sub1*, sub2*, next*: int32

  IRArena* = object
    sExprs*: array[MAX_SEXPRS, SExpr]
    numS*: int32
    aExprs*: array[MAX_AEXPRS, AExpr]
    numA*: int32
    cExprs*: array[MAX_CEXPRS, CExpr]
    numC*: int32
    cAtoms*: array[MAX_ATOMS, CAtom]
    numCAtoms*: int32
    nextVar*: int32

var gArena*: IRArena

proc resetArena*(baseVar: int32 = 100) =
  gArena.numS = 0
  gArena.numA = 0
  gArena.numC = 0
  gArena.numCAtoms = 0
  gArena.nextVar = baseVar

proc freshVar*(): int32 =
  result = gArena.nextVar
  gArena.nextVar += 1

proc sLit*(v: int64): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skLit, imm: v, a: -1, b: -1, c: -1)

proc sVar*(v: int32): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skVar, varId: v, a: -1, b: -1, c: -1)

proc sPrim*(op: PrimOp, lhs, rhs: int32): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skPrim, op: op, a: lhs, b: rhs, c: -1)

proc sIf*(cond, t, e: int32): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skIf, a: cond, b: t, c: e)

proc sLet*(v, valE, bodyE: int32): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skLet, varId: v, a: valE, b: bodyE, c: -1)

proc sLam*(param, bodyE: int32): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skLam, paramId: param, a: bodyE, b: -1, c: -1)

proc sLetRec*(fvar, param, fnBody, bodyE: int32): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skLetRec, varId: fvar, paramId: param, a: fnBody, b: bodyE, c: -1)

proc sApp*(fnE, argE: int32): int32 =
  result = gArena.numS
  gArena.numS += 1
  gArena.sExprs[result] = SExpr(kind: skApp, a: fnE, b: argE, c: -1)
