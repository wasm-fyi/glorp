{.push checks: off.}

import ir

const
  MAX_ENV  = 4096
  MAX_VALS = 2048

type
  ValKind* = enum
    vkInt, vkClos, vkCont, vkHaltCont

  Val* = object
    kind*: ValKind
    i*: int64
    param*: int32
    kParam*: int32
    body*: int32
    envHead*: int32

  EnvNode = object
    varId: int32
    val: Val
    prev: int32

var gEnv: array[MAX_ENV, EnvNode]
var gNumEnv: int32 = 0

proc resetEval*() =
  gNumEnv = 0

proc pushEnv(head: int32, varId: int32, v: Val): int32 =
  result = gNumEnv
  gNumEnv += 1
  gEnv[result] = EnvNode(varId: varId, val: v, prev: head)

proc lookupEnv(head: int32, varId: int32): Val =
  var cur = head
  while cur >= 0:
    if gEnv[cur].varId == varId:
      return gEnv[cur].val
    cur = gEnv[cur].prev
  Val(kind: vkInt, i: 0, envHead: -1)

proc evalPrim(op: PrimOp, a, b: int64): int64 =
  case op
  of opAdd: a + b
  of opSub: a - b
  of opMul: a * b
  of opEq: (if a == b: 1'i64 else: 0'i64)
  of opLt: (if a < b: 1'i64 else: 0'i64)

proc evalSource*(e: int32, env: int32): Val =
  let se = gArena.sExprs[e]
  case se.kind
  of skLit:
    Val(kind: vkInt, i: se.imm, envHead: -1)
  of skVar:
    lookupEnv(env, se.varId)
  of skPrim:
    let va = evalSource(se.a, env)
    let vb = evalSource(se.b, env)
    Val(kind: vkInt, i: evalPrim(se.op, va.i, vb.i), envHead: -1)
  of skIf:
    let vc = evalSource(se.a, env)
    if vc.i != 0: evalSource(se.b, env) else: evalSource(se.c, env)
  of skLet:
    let vv = evalSource(se.a, env)
    let nenv = pushEnv(env, se.varId, vv)
    evalSource(se.b, nenv)
  of skLam:
    Val(kind: vkClos, param: se.paramId, body: se.a, envHead: env)
  of skLetRec:
    let slot = gNumEnv
    gNumEnv += 1
    gEnv[slot] = EnvNode(
      varId: se.varId,
      val: Val(kind: vkClos, param: se.paramId, body: se.a, envHead: slot),
      prev: env
    )
    evalSource(se.b, slot)
  of skApp:
    let vf = evalSource(se.a, env)
    let va = evalSource(se.b, env)
    let callEnv = pushEnv(vf.envHead, vf.param, va)
    evalSource(vf.body, callEnv)

proc evalAnfAtom(a: AAtom, env: int32): Val =
  case a.kind
  of akLit: Val(kind: vkInt, i: a.val, envHead: -1)
  of akVar: lookupEnv(env, int32(a.val))

proc evalAnf*(aIdx: int32, env: int32): Val =
  var cur = aIdx
  var curEnv = env
  while true:
    let ae = gArena.aExprs[cur]
    case ae.kind
    of anHalt:
      return evalAnfAtom(ae.atom1, curEnv)
    of anTailPrim:
      let va = evalAnfAtom(ae.atom1, curEnv)
      let vb = evalAnfAtom(ae.atom2, curEnv)
      return Val(kind: vkInt, i: evalPrim(ae.op, va.i, vb.i), envHead: -1)
    of anTailApp:
      let vf = evalAnfAtom(ae.atom1, curEnv)
      let va = evalAnfAtom(ae.atom2, curEnv)
      curEnv = pushEnv(vf.envHead, vf.param, va)
      cur = vf.body
    of anTailIf:
      let vc = evalAnfAtom(ae.atom1, curEnv)
      cur = if vc.i != 0: ae.sub1 else: ae.sub2
    of anLetAtom:
      let va = evalAnfAtom(ae.atom1, curEnv)
      curEnv = pushEnv(curEnv, ae.dst, va)
      cur = ae.body
    of anLetPrim:
      let va = evalAnfAtom(ae.atom1, curEnv)
      let vb = evalAnfAtom(ae.atom2, curEnv)
      curEnv = pushEnv(curEnv, ae.dst, Val(kind: vkInt, i: evalPrim(ae.op, va.i, vb.i), envHead: -1))
      cur = ae.body
    of anLetApp:
      let vf = evalAnfAtom(ae.atom1, curEnv)
      let va = evalAnfAtom(ae.atom2, curEnv)
      let resV = evalAnf(vf.body, pushEnv(vf.envHead, vf.param, va))
      curEnv = pushEnv(curEnv, ae.dst, resV)
      cur = ae.body
    of anLetLam:
      let clos = Val(kind: vkClos, param: ae.param, body: ae.sub1, envHead: curEnv)
      curEnv = pushEnv(curEnv, ae.dst, clos)
      cur = ae.body
    of anLetRec:
      let slot = gNumEnv
      gNumEnv += 1
      gEnv[slot] = EnvNode(
        varId: ae.dst,
        val: Val(kind: vkClos, param: ae.param, body: ae.sub1, envHead: slot),
        prev: curEnv
      )
      curEnv = slot
      cur = ae.body
    of anLetIf:
      let vc = evalAnfAtom(ae.atom1, curEnv)
      let branchRes = evalAnf(if vc.i != 0: ae.sub1 else: ae.sub2, curEnv)
      curEnv = pushEnv(curEnv, ae.dst, branchRes)
      cur = ae.body

proc evalCpsAtom(atomIdx: int32, env: int32): Val =
  let a = gArena.cAtoms[atomIdx]
  case a.kind
  of cakLit:
    Val(kind: vkInt, i: a.imm, envHead: -1)
  of cakVar:
    lookupEnv(env, a.varId)
  of cakLam:
    Val(kind: vkClos, param: a.param, kParam: a.kParam, body: a.body, envHead: env)
  of cakContLam:
    Val(kind: vkCont, param: a.param, body: a.body, envHead: env)

# Pure tail-recursive CPS trampoline (constant stack depth!)
proc evalCps*(cIdx: int32, env: int32): Val =
  var cur = cIdx
  var curEnv = env
  while true:
    let ce = gArena.cExprs[cur]
    case ce.kind
    of ckHalt:
      return evalCpsAtom(ce.a1, curEnv)
    of ckLetPrim:
      let va = evalCpsAtom(ce.a1, curEnv)
      let vb = evalCpsAtom(ce.a2, curEnv)
      curEnv = pushEnv(curEnv, ce.dst, Val(kind: vkInt, i: evalPrim(ce.op, va.i, vb.i), envHead: -1))
      cur = ce.next
    of ckLetLam:
      let va = evalCpsAtom(ce.a1, curEnv)
      curEnv = pushEnv(curEnv, ce.dst, va)
      cur = ce.next
    of ckLetRec:
      let slot = gNumEnv
      gNumEnv += 1
      gEnv[slot] = EnvNode(
        varId: ce.dst,
        val: Val(kind: vkClos, param: ce.param, kParam: ce.kParam, body: ce.sub1, envHead: slot),
        prev: curEnv
      )
      curEnv = slot
      cur = ce.next
    of ckIf:
      let vc = evalCpsAtom(ce.a1, curEnv)
      cur = if vc.i != 0: ce.sub1 else: ce.sub2
    of ckAppFn:
      let vf = evalCpsAtom(ce.a1, curEnv)
      let va = evalCpsAtom(ce.a2, curEnv)
      let vk = evalCpsAtom(ce.a3, curEnv)
      var nextEnv = pushEnv(vf.envHead, vf.param, va)
      nextEnv = pushEnv(nextEnv, vf.kParam, vk)
      curEnv = nextEnv
      cur = vf.body
    of ckAppCont:
      let vk = evalCpsAtom(ce.a1, curEnv)
      let va = evalCpsAtom(ce.a2, curEnv)
      if vk.kind == vkHaltCont:
        return va
      curEnv = pushEnv(vk.envHead, vk.param, va)
      cur = vk.body
