{.push checks: off.}

import ir

const MAX_META_K = 512

type
  MetaKKind = enum
    mkHalt,        # top-level halt continuation
    mkDynVar,      # object-level continuation variable k (no eta-redex!)
    mkPrimL,       # lhs evaluated, evaluate rhs then op
    mkPrimR,       # op(lhsAtom, rhsAtom) -> nextMK
    mkAppFn,       # fn evaluated, evaluate arg
    mkAppArg,      # call(fnAtom, argAtom, reify(nextMK))
    mkLetBody,     # bind var = valAtom, convert body with nextMK
    mkIfCond       # branch on condAtom -> then/else with reified/shared nextMK

  MetaK = object
    kind: MetaKKind
    op: PrimOp
    varId: int32
    atomIdx: int32
    e1, e2: int32
    nextMK: int32

var gMetaKs: array[MAX_META_K, MetaK]
var gNumMetaKs: int32 = 0

proc pushMK(k: MetaK): int32 =
  result = gNumMetaKs
  gNumMetaKs += 1
  gMetaKs[result] = k

proc emitAtom(a: CAtom): int32 =
  result = gArena.numCAtoms
  gArena.numCAtoms += 1
  gArena.cAtoms[result] = a

proc emitC(c: CExpr): int32 =
  result = gArena.numC
  gArena.numC += 1
  gArena.cExprs[result] = c

proc cpsTransform(e: int32, mkIdx: int32): int32
proc applyMK(mkIdx: int32, atomIdx: int32): int32

# Reifies a static meta-continuation into an object-level CAtom.
# Crucially: if mk is mkDynVar(k), returns CVar(k) directly (proper tail call, zero eta-redex!).
proc reifyMK(mkIdx: int32): int32 =
  let mk = gMetaKs[mkIdx]
  if mk.kind == mkDynVar:
    return emitAtom(CAtom(kind: cakVar, varId: mk.varId, body: -1))
  let x = freshVar()
  let xAtom = emitAtom(CAtom(kind: cakVar, varId: x, body: -1))
  let body = applyMK(mkIdx, xAtom)
  emitAtom(CAtom(kind: cakContLam, param: x, body: body))

proc applyMK(mkIdx: int32, atomIdx: int32): int32 =
  let mk = gMetaKs[mkIdx]
  case mk.kind
  of mkHalt:
    emitC(CExpr(kind: ckHalt, a1: atomIdx, sub1: -1, sub2: -1, next: -1))
  of mkDynVar:
    let kAtom = emitAtom(CAtom(kind: cakVar, varId: mk.varId, body: -1))
    emitC(CExpr(kind: ckAppCont, a1: kAtom, a2: atomIdx, sub1: -1, sub2: -1, next: -1))
  of mkPrimL:
    let rk = pushMK(MetaK(kind: mkPrimR, op: mk.op, atomIdx: atomIdx, nextMK: mk.nextMK))
    cpsTransform(mk.e1, rk)
  of mkPrimR:
    let resV = freshVar()
    let resAtom = emitAtom(CAtom(kind: cakVar, varId: resV, body: -1))
    let rest = applyMK(mk.nextMK, resAtom)
    emitC(CExpr(kind: ckLetPrim, op: mk.op, dst: resV, a1: mk.atomIdx, a2: atomIdx, next: rest, sub1: -1, sub2: -1))
  of mkAppFn:
    let ak = pushMK(MetaK(kind: mkAppArg, atomIdx: atomIdx, nextMK: mk.nextMK))
    cpsTransform(mk.e1, ak)
  of mkAppArg:
    let kAtom = reifyMK(mk.nextMK)
    emitC(CExpr(kind: ckAppFn, a1: mk.atomIdx, a2: atomIdx, a3: kAtom, sub1: -1, sub2: -1, next: -1))
  of mkLetBody:
    let rest = cpsTransform(mk.e1, mk.nextMK)
    emitC(CExpr(kind: ckLetLam, dst: mk.varId, a1: atomIdx, next: rest, sub1: -1, sub2: -1))
  of mkIfCond:
    # Share outer continuation if non-trivial by binding a join continuation variable when needed
    let nextK = gMetaKs[mk.nextMK]
    if nextK.kind == mkHalt or nextK.kind == mkDynVar:
      let tC = cpsTransform(mk.e1, mk.nextMK)
      let eC = cpsTransform(mk.e2, mk.nextMK)
      emitC(CExpr(kind: ckIf, a1: atomIdx, sub1: tC, sub2: eC, next: -1))
    else:
      # Bind join continuation kJoin to avoid code duplication across branches
      let joinK = freshVar()
      let joinAtom = reifyMK(mk.nextMK)
      let dynMK = pushMK(MetaK(kind: mkDynVar, varId: joinK))
      let tC = cpsTransform(mk.e1, dynMK)
      let eC = cpsTransform(mk.e2, dynMK)
      let ifC = emitC(CExpr(kind: ckIf, a1: atomIdx, sub1: tC, sub2: eC, next: -1))
      emitC(CExpr(kind: ckLetLam, dst: joinK, a1: joinAtom, next: ifC, sub1: -1, sub2: -1))

proc cpsTransform(e: int32, mkIdx: int32): int32 =
  let se = gArena.sExprs[e]
  case se.kind
  of skLit:
    let a = emitAtom(CAtom(kind: cakLit, imm: se.imm, body: -1))
    applyMK(mkIdx, a)
  of skVar:
    let a = emitAtom(CAtom(kind: cakVar, varId: se.varId, body: -1))
    applyMK(mkIdx, a)
  of skLam:
    let kParam = freshVar()
    let fnMK = pushMK(MetaK(kind: mkDynVar, varId: kParam))
    let fnBody = cpsTransform(se.a, fnMK)
    let lamAtom = emitAtom(CAtom(kind: cakLam, param: se.paramId, kParam: kParam, body: fnBody))
    applyMK(mkIdx, lamAtom)
  of skLet:
    let lk = pushMK(MetaK(kind: mkLetBody, varId: se.varId, e1: se.b, nextMK: mkIdx))
    cpsTransform(se.a, lk)
  of skLetRec:
    let kParam = freshVar()
    let fnMK = pushMK(MetaK(kind: mkDynVar, varId: kParam))
    let fnBody = cpsTransform(se.a, fnMK)
    let rest = cpsTransform(se.b, mkIdx)
    emitC(CExpr(kind: ckLetRec, dst: se.varId, param: se.paramId, kParam: kParam, sub1: fnBody, next: rest, sub2: -1))
  of skPrim:
    let lk = pushMK(MetaK(kind: mkPrimL, op: se.op, e1: se.b, nextMK: mkIdx))
    cpsTransform(se.a, lk)
  of skApp:
    let fk = pushMK(MetaK(kind: mkAppFn, e1: se.b, nextMK: mkIdx))
    cpsTransform(se.a, fk)
  of skIf:
    let ck = pushMK(MetaK(kind: mkIfCond, e1: se.b, e2: se.c, nextMK: mkIdx))
    cpsTransform(se.a, ck)

proc convertToCpsOnePass*(root: int32): int32 =
  gNumMetaKs = 0
  let haltMK = pushMK(MetaK(kind: mkHalt))
  cpsTransform(root, haltMK)

proc verifyCpsNoAdminRedexAtom*(atomIdx: int32): bool

proc verifyCpsNoAdminRedex*(cIdx: int32): bool =
  if cIdx < 0 or cIdx >= gArena.numC: return false
  let ce = gArena.cExprs[cIdx]
  case ce.kind
  of ckHalt:
    true
  of ckLetPrim:
    verifyCpsNoAdminRedex(ce.next)
  of ckLetLam:
    let a = gArena.cAtoms[ce.a1]
    if a.kind == cakContLam or a.kind == cakLam:
      if not verifyCpsNoAdminRedex(a.body): return false
    verifyCpsNoAdminRedex(ce.next)
  of ckLetRec:
    verifyCpsNoAdminRedex(ce.sub1) and verifyCpsNoAdminRedex(ce.next)
  of ckIf:
    verifyCpsNoAdminRedex(ce.sub1) and verifyCpsNoAdminRedex(ce.sub2)
  of ckAppFn:
    # Check kAtom is never a trivial eta-redex (λx. k x)
    let ka = gArena.cAtoms[ce.a3]
    if ka.kind == cakContLam:
      let kb = gArena.cExprs[ka.body]
      if kb.kind == ckAppCont:
        let vArg = gArena.cAtoms[kb.a2]
        if vArg.kind == cakVar and vArg.varId == ka.param:
          return false # administrative eta-redex detected!
      if not verifyCpsNoAdminRedex(ka.body): return false
    verifyCpsNoAdminRedexAtom(ce.a1) and verifyCpsNoAdminRedexAtom(ce.a2)
  of ckAppCont:
    # Must never apply a literal cakContLam directly (that would be an administrative beta-redex!)
    let ka = gArena.cAtoms[ce.a1]
    if ka.kind == cakContLam: return false
    true

proc verifyCpsNoAdminRedexAtom*(atomIdx: int32): bool =
  let a = gArena.cAtoms[atomIdx]
  if a.kind == cakLam or a.kind == cakContLam:
    return verifyCpsNoAdminRedex(a.body)
  true
