{.push checks: off.}

import ast

const
  MaxVals* = 32768
  MaxEnvs* = 32768
  MaxConts* = 65536
  MaxBoxes* = 4096

type
  ValKind* = enum
    vkInt
    vkBool
    vkNil
    vkPair
    vkBox
    vkClosure
    vkCont

  Val* = object
    kind*: ValKind
    a*: int32
    b*: int32
    c*: int32

  EnvNode* = object
    sym*: int32
    valId*: int32
    parent*: int32

  ContKind* = enum
    ckHalt
    ckAppFn
    ckAppArg
    ckPrim1
    ckPrim2L
    ckPrim2R
    ckIf
    ckSeq
    ckCallCC

  ContFrame* = object
    kind*: ContKind
    a*: int32
    b*: int32
    c*: int32
    next*: int32

  CekStats* = object
    ok*: bool
    resultVal*: Val
    steps*: uint64
    contCaptured*: uint32
    contInvoked*: uint32
    envAlloc*: uint32
    contAlloc*: uint32

var
  gVals*: array[MaxVals, Val]
  gValCount*: int32 = 0
  gEnvs*: array[MaxEnvs, EnvNode]
  gEnvCount*: int32 = 0
  gConts*: array[MaxConts, ContFrame]
  gContCount*: int32 = 0
  gBoxes*: array[MaxBoxes, int32]
  gBoxCount*: int32 = 0

proc resetCek*() =
  gValCount = 0
  gEnvCount = 0
  gContCount = 0
  gBoxCount = 0

proc allocVal(v: Val): int32 {.inline.} =
  if gValCount >= MaxVals:
    return -1
  let id = gValCount
  gVals[id] = v
  gValCount += 1
  id

proc allocEnv(sym, valId, parent: int32): int32 {.inline.} =
  if gEnvCount >= MaxEnvs:
    return -1
  let id = gEnvCount
  gEnvs[id] = EnvNode(sym: sym, valId: valId, parent: parent)
  gEnvCount += 1
  id

proc allocCont(cf: ContFrame): int32 {.inline.} =
  if gContCount >= MaxConts:
    return -1
  let id = gContCount
  gConts[id] = cf
  gContCount += 1
  id

proc lookupEnv(envId, sym: int32): int32 {.inline.} =
  var cur = envId
  while cur >= 0:
    if gEnvs[cur].sym == sym:
      return gEnvs[cur].valId
    cur = gEnvs[cur].parent
  -1

proc evalCek*(rootExpr: int32, maxSteps: uint64): CekStats =
  resetCek()
  var stats: CekStats
  stats.ok = false

  if rootExpr < 0 or rootExpr >= gExprCount:
    return stats

  let haltCont = allocCont(ContFrame(kind: ckHalt, next: -1))
  var ctrl = rootExpr
  var env: int32 = -1
  var cont = haltCont
  var returning = false
  var retValId: int32 = -1

  while stats.steps < maxSteps:
    stats.steps += 1'u64

    if not returning:
      let e = gExprs[ctrl]
      case e.kind
      of ekInt:
        retValId = allocVal(Val(kind: vkInt, a: e.a))
        if retValId < 0: return stats
        returning = true
      of ekBool:
        retValId = allocVal(Val(kind: vkBool, a: e.a))
        if retValId < 0: return stats
        returning = true
      of ekNil:
        retValId = allocVal(Val(kind: vkNil))
        if retValId < 0: return stats
        returning = true
      of ekVar:
        let vid = lookupEnv(env, e.a)
        if vid < 0: return stats
        retValId = vid
        returning = true
      of ekLam:
        retValId = allocVal(Val(kind: vkClosure, a: e.a, b: e.b, c: env))
        if retValId < 0: return stats
        returning = true
      of ekLetRec:
        # Allocate placeholder env node + closure pointing to that env node for recursion
        let recEnv = allocEnv(e.a, 0, env)
        if recEnv < 0: return stats
        let cloVal = allocVal(Val(kind: vkClosure, a: e.b, b: e.c, c: recEnv))
        if cloVal < 0: return stats
        gEnvs[recEnv].valId = cloVal
        ctrl = e.d
        env = recEnv
      of ekApp:
        let nk = allocCont(ContFrame(kind: ckAppFn, a: e.b, b: env, next: cont))
        if nk < 0: return stats
        cont = nk
        ctrl = e.a
      of ekPrim1:
        let nk = allocCont(ContFrame(kind: ckPrim1, a: e.a, next: cont))
        if nk < 0: return stats
        cont = nk
        ctrl = e.b
      of ekPrim2:
        let nk = allocCont(ContFrame(kind: ckPrim2L, a: e.a, b: e.c, c: env, next: cont))
        if nk < 0: return stats
        cont = nk
        ctrl = e.b
      of ekIf:
        let nk = allocCont(ContFrame(kind: ckIf, a: e.b, b: e.c, c: env, next: cont))
        if nk < 0: return stats
        cont = nk
        ctrl = e.a
      of ekSeq:
        let nk = allocCont(ContFrame(kind: ckSeq, a: e.b, b: env, next: cont))
        if nk < 0: return stats
        cont = nk
        ctrl = e.a
      of ekCallCC:
        let nk = allocCont(ContFrame(kind: ckCallCC, next: cont))
        if nk < 0: return stats
        cont = nk
        ctrl = e.a
    else:
      # Returning retValId into continuation `cont`
      let cf = gConts[cont]
      case cf.kind
      of ckHalt:
        stats.ok = true
        stats.resultVal = gVals[retValId]
        stats.envAlloc = uint32(gEnvCount)
        stats.contAlloc = uint32(gContCount)
        return stats
      of ckAppFn:
        let nk = allocCont(ContFrame(kind: ckAppArg, a: retValId, next: cf.next))
        if nk < 0: return stats
        cont = nk
        ctrl = cf.a
        env = cf.b
        returning = false
      of ckAppArg:
        let fnVal = gVals[cf.a]
        if fnVal.kind == vkClosure:
          let newEnv = allocEnv(fnVal.a, retValId, fnVal.c)
          if newEnv < 0: return stats
          ctrl = fnVal.b
          env = newEnv
          cont = cf.next
          returning = false
        elif fnVal.kind == vkCont:
          # Reinstate captured continuation, discarding current continuation!
          stats.contInvoked += 1'u32
          cont = fnVal.a
          # retValId stays unchanged and flows directly into reinstated `cont`!
        else:
          return stats
      of ckPrim1:
        let v = gVals[retValId]
        let op = Prim1Op(cf.a)
        var outId: int32 = -1
        case op
        of p1Neg:
          if v.kind != vkInt: return stats
          outId = allocVal(Val(kind: vkInt, a: -v.a))
        of p1Not:
          if v.kind != vkBool: return stats
          outId = allocVal(Val(kind: vkBool, a: if v.a == 0: 1 else: 0))
        of p1IsZero:
          if v.kind != vkInt: return stats
          outId = allocVal(Val(kind: vkBool, a: if v.a == 0: 1 else: 0))
        of p1IsNull:
          outId = allocVal(Val(kind: vkBool, a: if v.kind == vkNil: 1 else: 0))
        of p1Car:
          if v.kind != vkPair: return stats
          outId = v.a
        of p1Cdr:
          if v.kind != vkPair: return stats
          outId = v.b
        of p1Box:
          if gBoxCount >= MaxBoxes: return stats
          let bid = gBoxCount
          gBoxes[bid] = retValId
          gBoxCount += 1
          outId = allocVal(Val(kind: vkBox, a: bid))
        of p1Unbox:
          if v.kind != vkBox: return stats
          outId = gBoxes[v.a]
        if outId < 0: return stats
        retValId = outId
        cont = cf.next
      of ckPrim2L:
        let nk = allocCont(ContFrame(kind: ckPrim2R, a: cf.a, b: retValId, next: cf.next))
        if nk < 0: return stats
        cont = nk
        ctrl = cf.b
        env = cf.c
        returning = false
      of ckPrim2R:
        let lv = gVals[cf.b]
        let rv = gVals[retValId]
        let op = Prim2Op(cf.a)
        var outId: int32 = -1
        case op
        of p2Add:
          if lv.kind != vkInt or rv.kind != vkInt: return stats
          outId = allocVal(Val(kind: vkInt, a: lv.a + rv.a))
        of p2Sub:
          if lv.kind != vkInt or rv.kind != vkInt: return stats
          outId = allocVal(Val(kind: vkInt, a: lv.a - rv.a))
        of p2Mul:
          if lv.kind != vkInt or rv.kind != vkInt: return stats
          outId = allocVal(Val(kind: vkInt, a: lv.a * rv.a))
        of p2Div:
          if lv.kind != vkInt or rv.kind != vkInt or rv.a == 0: return stats
          outId = allocVal(Val(kind: vkInt, a: lv.a div rv.a))
        of p2Mod:
          if lv.kind != vkInt or rv.kind != vkInt or rv.a == 0: return stats
          outId = allocVal(Val(kind: vkInt, a: lv.a mod rv.a))
        of p2Eq:
          if lv.kind == vkInt and rv.kind == vkInt:
            outId = allocVal(Val(kind: vkBool, a: if lv.a == rv.a: 1 else: 0))
          elif lv.kind == vkBool and rv.kind == vkBool:
            outId = allocVal(Val(kind: vkBool, a: if lv.a == rv.a: 1 else: 0))
          else:
            return stats
        of p2Lt:
          if lv.kind != vkInt or rv.kind != vkInt: return stats
          outId = allocVal(Val(kind: vkBool, a: if lv.a < rv.a: 1 else: 0))
        of p2Cons:
          outId = allocVal(Val(kind: vkPair, a: cf.b, b: retValId))
        of p2SetBox:
          if lv.kind != vkBox: return stats
          gBoxes[lv.a] = retValId
          outId = retValId
        if outId < 0: return stats
        retValId = outId
        cont = cf.next
      of ckIf:
        let condV = gVals[retValId]
        let truthy = not (condV.kind == vkBool and condV.a == 0)
        ctrl = if truthy: cf.a else: cf.b
        env = cf.c
        cont = cf.next
        returning = false
      of ckSeq:
        ctrl = cf.a
        env = cf.b
        cont = cf.next
        returning = false
      of ckCallCC:
        let fnVal = gVals[retValId]
        stats.contCaptured += 1'u32
        let kVal = allocVal(Val(kind: vkCont, a: cf.next))
        if kVal < 0: return stats
        if fnVal.kind == vkClosure:
          let newEnv = allocEnv(fnVal.a, kVal, fnVal.c)
          if newEnv < 0: return stats
          ctrl = fnVal.b
          env = newEnv
          cont = cf.next
          returning = false
        elif fnVal.kind == vkCont:
          stats.contInvoked += 1'u32
          retValId = kVal
          cont = fnVal.a
        else:
          return stats

  stats
