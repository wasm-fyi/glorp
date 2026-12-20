{.push checks: off.}

import ir

const MAX_KONT = 256

type
  AnfKontKind = enum
    akTail,
    akBindVar,     # let dst = [] in norm(body, nextK)
    akPrimL,       # norm(rhs) with atomL
    akPrimR,       # op(atomL, []) -> nextK
    akAppFn,       # norm(arg) with atomFn
    akAppArg,      # app(atomFn, []) -> nextK
    akIfCond       # if [] then t else e -> nextK

  AnfKont = object
    kind: AnfKontKind
    op: PrimOp
    varId: int32
    atom: AAtom
    e1, e2: int32
    nextK: int32

var gAnfKonts: array[MAX_KONT, AnfKont]
var gNumAnfKonts: int32 = 0

proc pushAnfK(k: AnfKont): int32 =
  result = gNumAnfKonts
  gNumAnfKonts += 1
  gAnfKonts[result] = k

proc emitA(ae: AExpr): int32 =
  result = gArena.numA
  gArena.numA += 1
  gArena.aExprs[result] = ae

proc normExpr(e: int32, kIdx: int32): int32
proc normToAtom(e: int32, kIdx: int32): int32

proc applyAnfK(kIdx: int32, atom: AAtom): int32 =
  let k = gAnfKonts[kIdx]
  case k.kind
  of akTail:
    emitA(AExpr(kind: anHalt, atom1: atom, sub1: -1, sub2: -1, body: -1))
  of akBindVar:
    let rest = normExpr(k.e1, k.nextK)
    emitA(AExpr(kind: anLetAtom, dst: k.varId, atom1: atom, body: rest, sub1: -1, sub2: -1))
  of akPrimL:
    let rk = pushAnfK(AnfKont(kind: akPrimR, op: k.op, atom: atom, nextK: k.nextK))
    normToAtom(k.e1, rk)
  of akPrimR:
    let nextK = gAnfKonts[k.nextK]
    if nextK.kind == akTail:
      emitA(AExpr(kind: anTailPrim, op: k.op, atom1: k.atom, atom2: atom, sub1: -1, sub2: -1, body: -1))
    elif nextK.kind == akBindVar:
      let v = nextK.varId
      let rest = normExpr(nextK.e1, nextK.nextK)
      emitA(AExpr(kind: anLetPrim, op: k.op, dst: v, atom1: k.atom, atom2: atom, body: rest, sub1: -1, sub2: -1))
    else:
      let v = freshVar()
      let rest = applyAnfK(k.nextK, AAtom(kind: akVar, val: v))
      emitA(AExpr(kind: anLetPrim, op: k.op, dst: v, atom1: k.atom, atom2: atom, body: rest, sub1: -1, sub2: -1))
  of akAppFn:
    let ak = pushAnfK(AnfKont(kind: akAppArg, atom: atom, nextK: k.nextK))
    normToAtom(k.e1, ak)
  of akAppArg:
    let nextK = gAnfKonts[k.nextK]
    if nextK.kind == akTail:
      emitA(AExpr(kind: anTailApp, atom1: k.atom, atom2: atom, sub1: -1, sub2: -1, body: -1))
    elif nextK.kind == akBindVar:
      let v = nextK.varId
      let rest = normExpr(nextK.e1, nextK.nextK)
      emitA(AExpr(kind: anLetApp, dst: v, atom1: k.atom, atom2: atom, body: rest, sub1: -1, sub2: -1))
    else:
      let v = freshVar()
      let rest = applyAnfK(k.nextK, AAtom(kind: akVar, val: v))
      emitA(AExpr(kind: anLetApp, dst: v, atom1: k.atom, atom2: atom, body: rest, sub1: -1, sub2: -1))
  of akIfCond:
    let tailK = pushAnfK(AnfKont(kind: akTail))
    let nextK = gAnfKonts[k.nextK]
    if nextK.kind == akTail:
      let tA = normExpr(k.e1, tailK)
      let eA = normExpr(k.e2, tailK)
      emitA(AExpr(kind: anTailIf, atom1: atom, sub1: tA, sub2: eA, body: -1))
    elif nextK.kind == akBindVar:
      let tA = normExpr(k.e1, tailK)
      let eA = normExpr(k.e2, tailK)
      let rest = normExpr(nextK.e1, nextK.nextK)
      emitA(AExpr(kind: anLetIf, dst: nextK.varId, atom1: atom, sub1: tA, sub2: eA, body: rest))
    else:
      let tA = normExpr(k.e1, tailK)
      let eA = normExpr(k.e2, tailK)
      let v = freshVar()
      let rest = applyAnfK(k.nextK, AAtom(kind: akVar, val: v))
      emitA(AExpr(kind: anLetIf, dst: v, atom1: atom, sub1: tA, sub2: eA, body: rest))

proc normToAtom(e: int32, kIdx: int32): int32 =
  let se = gArena.sExprs[e]
  case se.kind
  of skLit:
    applyAnfK(kIdx, AAtom(kind: akLit, val: se.imm))
  of skVar:
    applyAnfK(kIdx, AAtom(kind: akVar, val: se.varId))
  of skLam:
    let tailK = pushAnfK(AnfKont(kind: akTail))
    let fnBody = normExpr(se.a, tailK)
    let v = freshVar()
    let rest = applyAnfK(kIdx, AAtom(kind: akVar, val: v))
    emitA(AExpr(kind: anLetLam, dst: v, param: se.paramId, sub1: fnBody, sub2: -1, body: rest))
  of skLet:
    let bk = pushAnfK(AnfKont(kind: akBindVar, varId: se.varId, e1: se.b, nextK: kIdx))
    normExpr(se.a, bk)
  of skLetRec:
    let tailK = pushAnfK(AnfKont(kind: akTail))
    let fnBody = normExpr(se.a, tailK)
    let rest = normExpr(se.b, kIdx)
    emitA(AExpr(kind: anLetRec, dst: se.varId, param: se.paramId, sub1: fnBody, sub2: -1, body: rest))
  of skPrim:
    let lk = pushAnfK(AnfKont(kind: akPrimL, op: se.op, e1: se.b, nextK: kIdx))
    normToAtom(se.a, lk)
  of skApp:
    let fk = pushAnfK(AnfKont(kind: akAppFn, e1: se.b, nextK: kIdx))
    normToAtom(se.a, fk)
  of skIf:
    let ck = pushAnfK(AnfKont(kind: akIfCond, e1: se.b, e2: se.c, nextK: kIdx))
    normToAtom(se.a, ck)

proc normExpr(e: int32, kIdx: int32): int32 =
  normToAtom(e, kIdx)

proc convertToAnf*(root: int32): int32 =
  gNumAnfKonts = 0
  let tailK = pushAnfK(AnfKont(kind: akTail))
  normExpr(root, tailK)

proc verifyAnf*(aIdx: int32): bool =
  if aIdx < 0 or aIdx >= gArena.numA: return false
  let ae = gArena.aExprs[aIdx]
  case ae.kind
  of anHalt, anTailPrim, anTailApp:
    true
  of anLetPrim, anLetApp, anLetAtom:
    verifyAnf(ae.body)
  of anLetLam, anLetRec:
    verifyAnf(ae.sub1) and verifyAnf(ae.body)
  of anTailIf:
    verifyAnf(ae.sub1) and verifyAnf(ae.sub2)
  of anLetIf:
    verifyAnf(ae.sub1) and verifyAnf(ae.sub2) and verifyAnf(ae.body)
