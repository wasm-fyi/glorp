{.push checks: off.}

const
  MaxExprs* = 4096

type
  Prim1Op* = enum
    p1Neg
    p1Not
    p1IsZero
    p1IsNull
    p1Car
    p1Cdr
    p1Box
    p1Unbox

  Prim2Op* = enum
    p2Add
    p2Sub
    p2Mul
    p2Div
    p2Mod
    p2Eq
    p2Lt
    p2Cons
    p2SetBox

  ExprKind* = enum
    ekInt
    ekBool
    ekNil
    ekVar
    ekLam
    ekApp
    ekPrim1
    ekPrim2
    ekIf
    ekLetRec
    ekCallCC
    ekSeq

  Expr* = object
    kind*: ExprKind
    a*: int32
    b*: int32
    c*: int32
    d*: int32

var
  gExprs*: array[MaxExprs, Expr]
  gExprCount*: int32 = 0

proc resetAst*() =
  gExprCount = 0

proc allocExpr(e: Expr): int32 =
  if gExprCount >= MaxExprs:
    return -1
  let id = gExprCount
  gExprs[id] = e
  gExprCount += 1
  id

proc eInt*(v: int32): int32 =
  allocExpr(Expr(kind: ekInt, a: v))

proc eBool*(b: bool): int32 =
  allocExpr(Expr(kind: ekBool, a: if b: 1 else: 0))

proc eNil*(): int32 =
  allocExpr(Expr(kind: ekNil))

proc eVar*(sym: int32): int32 =
  allocExpr(Expr(kind: ekVar, a: sym))

proc eLam*(param, body: int32): int32 =
  allocExpr(Expr(kind: ekLam, a: param, b: body))

proc eApp*(fnE, argE: int32): int32 =
  allocExpr(Expr(kind: ekApp, a: fnE, b: argE))

proc ePrim1*(op: Prim1Op, arg: int32): int32 =
  allocExpr(Expr(kind: ekPrim1, a: ord(op).int32, b: arg))

proc ePrim2*(op: Prim2Op, lhs, rhs: int32): int32 =
  allocExpr(Expr(kind: ekPrim2, a: ord(op).int32, b: lhs, c: rhs))

proc eIf*(condE, thenE, elseE: int32): int32 =
  allocExpr(Expr(kind: ekIf, a: condE, b: thenE, c: elseE))

proc eLetRec*(fnName, param, fnBody, inBody: int32): int32 =
  allocExpr(Expr(kind: ekLetRec, a: fnName, b: param, c: fnBody, d: inBody))

proc eCallCC*(fnE: int32): int32 =
  allocExpr(Expr(kind: ekCallCC, a: fnE))

proc eSeq*(firstE, secondE: int32): int32 =
  allocExpr(Expr(kind: ekSeq, a: firstE, b: secondE))

proc eLet*(name, valE, bodyE: int32): int32 =
  eApp(eLam(name, bodyE), valE)

proc eLam2*(p1, p2, body: int32): int32 =
  eLam(p1, eLam(p2, body))

proc eLam3*(p1, p2, p3, body: int32): int32 =
  eLam(p1, eLam(p2, eLam(p3, body)))

proc eApp2*(fnE, a1, a2: int32): int32 =
  eApp(eApp(fnE, a1), a2)

proc eApp3*(fnE, a1, a2, a3: int32): int32 =
  eApp(eApp(eApp(fnE, a1), a2), a3)
