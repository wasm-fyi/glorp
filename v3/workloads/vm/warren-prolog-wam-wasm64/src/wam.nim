{.push checks: off.}

import types

type
  WamVM* = object
    store*: array[STORE_SIZE, WamCell]
    trail*: array[TRAIL_SIZE, int32]
    pdl*: array[PDL_SIZE, int32]
    x*: array[MAX_XREGS, WamCell]
    code*: array[MAX_CODE, WamInstr]
    codeLen*: int32

    p*: int32
    cp*: int32
    e*: int32
    b*: int32
    b0*: int32
    h*: int32
    hb*: int32
    tr*: int32
    s*: int32
    mode*: WamMode
    numArgs*: int32

    fail*: bool
    halted*: bool

    solCount*: uint32
    stepCount*: uint64
    unifyCount*: uint64
    trailCount*: uint64
    backtrackCount*: uint64
    solHash*: uint64

var gWam*: WamVM

proc resetWam*(vm: var WamVM) =
  vm.codeLen = 0
  vm.p = 0
  vm.cp = -1
  vm.e = -1
  vm.b = -1
  vm.b0 = -1
  vm.h = 0
  vm.hb = 0
  vm.tr = 0
  vm.s = 0
  vm.mode = wmRead
  vm.numArgs = 0
  vm.fail = false
  vm.halted = false
  vm.solCount = 0
  vm.stepCount = 0
  vm.unifyCount = 0
  vm.trailCount = 0
  vm.backtrackCount = 0
  vm.solHash = 14695981039346656037'u64

proc resetRuntimeOnly*(vm: var WamVM) =
  vm.p = 0
  vm.cp = -1
  vm.e = -1
  vm.b = -1
  vm.b0 = -1
  vm.h = 0
  vm.hb = 0
  vm.tr = 0
  vm.s = 0
  vm.mode = wmRead
  vm.numArgs = 0
  vm.fail = false
  vm.halted = false
  vm.solCount = 0
  vm.stepCount = 0
  vm.unifyCount = 0
  vm.trailCount = 0
  vm.backtrackCount = 0
  vm.solHash = 14695981039346656037'u64

proc stkTop(vm: var WamVM): int32 {.inline.} =
  var top = STK_BASE
  if vm.e >= 0:
    let ee = vm.e + 3 + vm.store[vm.e + 2].val
    if ee > top: top = ee
  if vm.b >= 0:
    let be = vm.b + 8 + vm.store[vm.b + 0].val
    if be > top: top = be
  top

proc deref*(vm: var WamVM, addrIn: int32): int32 =
  var a = addrIn
  while true:
    let c = vm.store[a]
    if c.tag == tagRef and c.val != a:
      a = c.val
    else:
      return a

proc derefCell*(vm: var WamVM, cIn: WamCell): WamCell =
  var c = cIn
  while c.tag == tagRef:
    let nextC = vm.store[c.val]
    if nextC.tag == tagRef and nextC.val == c.val:
      return c
    c = nextC
  c

proc trailAddr(vm: var WamVM, a: int32) {.inline.} =
  if a < vm.hb or (vm.b >= 0 and a >= STK_BASE and a < vm.b):
    if vm.tr < TRAIL_SIZE:
      vm.trail[vm.tr] = a
      vm.tr += 1
      vm.trailCount += 1

proc unwindTrail(vm: var WamVM, trLow: int32, trHigh: int32) =
  var i = trLow
  while i < trHigh:
    let a = vm.trail[i]
    vm.store[a] = WamCell(tag: tagRef, val: a)
    i += 1

proc bindCells*(vm: var WamVM, a1: int32, a2: int32) =
  let c1 = vm.store[a1]
  let c2 = vm.store[a2]
  if c1.tag == tagRef and c2.tag == tagRef:
    if a1 == a2: return
    # Bind higher address (younger) to lower address (older)
    if a1 < a2:
      vm.store[a2] = WamCell(tag: tagRef, val: a1)
      vm.trailAddr(a2)
    else:
      vm.store[a1] = WamCell(tag: tagRef, val: a2)
      vm.trailAddr(a1)
  elif c1.tag == tagRef:
    vm.store[a1] = c2
    vm.trailAddr(a1)
  elif c2.tag == tagRef:
    vm.store[a2] = c1
    vm.trailAddr(a2)

proc unify*(vm: var WamVM, a1: int32, a2: int32): bool =
  vm.unifyCount += 1
  var pdlTop = 0'i32
  vm.pdl[pdlTop] = a1; pdlTop += 1
  vm.pdl[pdlTop] = a2; pdlTop += 1

  while pdlTop > 0:
    pdlTop -= 1
    let d2 = vm.deref(vm.pdl[pdlTop])
    pdlTop -= 1
    let d1 = vm.deref(vm.pdl[pdlTop])
    if d1 == d2: continue

    let c1 = vm.store[d1]
    let c2 = vm.store[d2]
    if c1.tag == tagRef or c2.tag == tagRef:
      vm.bindCells(d1, d2)
    else:
      if c1.tag != c2.tag:
        return false
      case c1.tag
      of tagCon, tagInt:
        if c1.val != c2.val: return false
      of tagLis:
        if pdlTop + 4 > PDL_SIZE: return false
        vm.pdl[pdlTop] = c1.val + 1; pdlTop += 1
        vm.pdl[pdlTop] = c2.val + 1; pdlTop += 1
        vm.pdl[pdlTop] = c1.val; pdlTop += 1
        vm.pdl[pdlTop] = c2.val; pdlTop += 1
      of tagStr:
        let f1 = vm.store[c1.val]
        let f2 = vm.store[c2.val]
        if f1.tag != tagFnc or f2.tag != tagFnc or f1.val != f2.val:
          return false
        let arity = fncArity(f1.val)
        if pdlTop + arity * 2 > PDL_SIZE: return false
        var i = arity
        while i >= 1:
          vm.pdl[pdlTop] = c1.val + i; pdlTop += 1
          vm.pdl[pdlTop] = c2.val + i; pdlTop += 1
          i -= 1
      of tagRef, tagFnc:
        return false
  true

proc pushCellToHeap*(vm: var WamVM, c: WamCell): int32 {.inline.} =
  let addrH = vm.h
  vm.store[addrH] = c
  vm.h += 1
  addrH

proc yAddr(vm: var WamVM, yn: int32): int32 {.inline.} =
  vm.e + 3 + yn

proc hashTermRec(vm: var WamVM, cIn: WamCell, hIn: uint64, depth: int32): uint64 =
  var h = hIn
  if depth > 64:
    return fnv1a64U64(h, 0xFEFE'u64)
  let c = vm.derefCell(cIn)
  h = fnv1a64U64(h, uint64(ord(c.tag)))
  case c.tag
  of tagRef:
    h = fnv1a64U64(h, 0xAA00'u64)
  of tagCon, tagInt:
    h = fnv1a64U64(h, cast[uint64](int64(c.val)))
  of tagLis:
    h = vm.hashTermRec(vm.store[c.val], h, depth + 1)
    h = vm.hashTermRec(vm.store[c.val + 1], h, depth + 1)
  of tagStr:
    let f = vm.store[c.val]
    h = fnv1a64U64(h, cast[uint64](int64(f.val)))
    let arity = fncArity(f.val)
    for i in 1 .. arity:
      h = vm.hashTermRec(vm.store[c.val + i], h, depth + 1)
  of tagFnc:
    h = fnv1a64U64(h, cast[uint64](int64(c.val)))
  h

proc doBacktrack(vm: var WamVM) =
  vm.backtrackCount += 1
  if vm.b < 0:
    vm.halted = true
    return
  let bp = vm.store[vm.b + 4].val
  vm.p = bp
  vm.fail = false

proc runWam*(vm: var WamVM, startPc: int32, maxSteps: uint64 = 10_000_000'u64): bool =
  vm.p = startPc
  vm.fail = false
  vm.halted = false

  while not vm.halted and vm.stepCount < maxSteps:
    if vm.fail:
      vm.doBacktrack()
      continue
    if vm.p < 0 or vm.p >= vm.codeLen:
      return false

    let ins = vm.code[vm.p]
    vm.stepCount += 1
    var nextP = vm.p + 1

    case ins.op
    of opNop:
      discard

    of opPutVarX:
      let ha = vm.pushCellToHeap(WamCell(tag: tagRef, val: vm.h))
      vm.x[ins.a] = WamCell(tag: tagRef, val: ha)
      vm.x[ins.b] = WamCell(tag: tagRef, val: ha)

    of opPutVarY:
      let ya = vm.yAddr(ins.a)
      vm.store[ya] = WamCell(tag: tagRef, val: ya)
      vm.x[ins.b] = WamCell(tag: tagRef, val: ya)

    of opPutValX:
      vm.x[ins.b] = vm.x[ins.a]

    of opPutValY:
      vm.x[ins.b] = vm.store[vm.yAddr(ins.a)]

    of opPutUnsafeValY:
      let ya = vm.yAddr(ins.a)
      let d = vm.deref(ya)
      if d >= vm.e:
        let ha = vm.pushCellToHeap(WamCell(tag: tagRef, val: vm.h))
        vm.bindCells(d, ha)
        vm.x[ins.b] = WamCell(tag: tagRef, val: ha)
      else:
        vm.x[ins.b] = vm.store[d]

    of opPutCon:
      vm.x[ins.b] = WamCell(tag: tagCon, val: ins.a)

    of opPutInt:
      vm.x[ins.b] = WamCell(tag: tagInt, val: ins.a)

    of opPutStr:
      let fIdx = vm.pushCellToHeap(WamCell(tag: tagFnc, val: ins.a))
      vm.x[ins.b] = WamCell(tag: tagStr, val: fIdx)
      vm.mode = wmWrite

    of opPutLis:
      vm.x[ins.a] = WamCell(tag: tagLis, val: vm.h)
      vm.mode = wmWrite

    of opPutVoid:
      discard

    of opGetVarX:
      vm.x[ins.a] = vm.x[ins.b]

    of opGetVarY:
      vm.store[vm.yAddr(ins.a)] = vm.x[ins.b]

    of opGetValX:
      let a1 = vm.pushCellToHeap(vm.x[ins.a])
      let a2 = vm.pushCellToHeap(vm.x[ins.b])
      if not vm.unify(a1, a2): vm.fail = true

    of opGetValY:
      let a1 = vm.yAddr(ins.a)
      let a2 = vm.pushCellToHeap(vm.x[ins.b])
      if not vm.unify(a1, a2): vm.fail = true

    of opGetCon:
      let c = vm.derefCell(vm.x[ins.b])
      if c.tag == tagRef:
        vm.store[c.val] = WamCell(tag: tagCon, val: ins.a)
        vm.trailAddr(c.val)
      elif c.tag != tagCon or c.val != ins.a:
        vm.fail = true

    of opGetInt:
      let c = vm.derefCell(vm.x[ins.b])
      if c.tag == tagRef:
        vm.store[c.val] = WamCell(tag: tagInt, val: ins.a)
        vm.trailAddr(c.val)
      elif c.tag != tagInt or c.val != ins.a:
        vm.fail = true

    of opGetStr:
      let c = vm.derefCell(vm.x[ins.b])
      case c.tag
      of tagRef:
        let fIdx = vm.pushCellToHeap(WamCell(tag: tagFnc, val: ins.a))
        vm.store[c.val] = WamCell(tag: tagStr, val: fIdx)
        vm.trailAddr(c.val)
        vm.mode = wmWrite
      of tagStr:
        if vm.store[c.val].val == ins.a:
          vm.s = c.val + 1
          vm.mode = wmRead
        else:
          vm.fail = true
      else:
        vm.fail = true

    of opGetLis:
      let c = vm.derefCell(vm.x[ins.a])
      case c.tag
      of tagRef:
        let lIdx = vm.h
        vm.store[c.val] = WamCell(tag: tagLis, val: lIdx)
        vm.trailAddr(c.val)
        vm.mode = wmWrite
      of tagLis:
        vm.s = c.val
        vm.mode = wmRead
      else:
        vm.fail = true

    of opUnifyVarX:
      if vm.mode == wmRead:
        vm.x[ins.a] = vm.store[vm.s]
      else:
        let ha = vm.pushCellToHeap(WamCell(tag: tagRef, val: vm.h))
        vm.x[ins.a] = WamCell(tag: tagRef, val: ha)
      vm.s += 1

    of opUnifyVarY:
      if vm.mode == wmRead:
        vm.store[vm.yAddr(ins.a)] = vm.store[vm.s]
      else:
        let ha = vm.pushCellToHeap(WamCell(tag: tagRef, val: vm.h))
        vm.store[vm.yAddr(ins.a)] = WamCell(tag: tagRef, val: ha)
      vm.s += 1

    of opUnifyValX:
      if vm.mode == wmRead:
        let a1 = vm.pushCellToHeap(vm.x[ins.a])
        if not vm.unify(a1, vm.s): vm.fail = true
      else:
        discard vm.pushCellToHeap(vm.x[ins.a])
      vm.s += 1

    of opUnifyValY:
      if vm.mode == wmRead:
        if not vm.unify(vm.yAddr(ins.a), vm.s): vm.fail = true
      else:
        discard vm.pushCellToHeap(vm.store[vm.yAddr(ins.a)])
      vm.s += 1

    of opUnifyLocalValX:
      if vm.mode == wmRead:
        let a1 = vm.pushCellToHeap(vm.x[ins.a])
        if not vm.unify(a1, vm.s): vm.fail = true
      else:
        let c = vm.derefCell(vm.x[ins.a])
        if c.tag == tagRef and c.val >= STK_BASE:
          let ha = vm.pushCellToHeap(WamCell(tag: tagRef, val: vm.h))
          vm.bindCells(c.val, ha)
        else:
          discard vm.pushCellToHeap(c)
      vm.s += 1

    of opUnifyLocalValY:
      if vm.mode == wmRead:
        if not vm.unify(vm.yAddr(ins.a), vm.s): vm.fail = true
      else:
        let ya = vm.yAddr(ins.a)
        let d = vm.deref(ya)
        let c = vm.store[d]
        if c.tag == tagRef and d >= STK_BASE:
          let ha = vm.pushCellToHeap(WamCell(tag: tagRef, val: vm.h))
          vm.bindCells(d, ha)
        else:
          discard vm.pushCellToHeap(c)
      vm.s += 1

    of opUnifyCon:
      if vm.mode == wmRead:
        let d = vm.deref(vm.s)
        let c = vm.store[d]
        if c.tag == tagRef:
          vm.store[d] = WamCell(tag: tagCon, val: ins.a)
          vm.trailAddr(d)
        elif c.tag != tagCon or c.val != ins.a:
          vm.fail = true
      else:
        discard vm.pushCellToHeap(WamCell(tag: tagCon, val: ins.a))
      vm.s += 1

    of opUnifyInt:
      if vm.mode == wmRead:
        let d = vm.deref(vm.s)
        let c = vm.store[d]
        if c.tag == tagRef:
          vm.store[d] = WamCell(tag: tagInt, val: ins.a)
          vm.trailAddr(d)
        elif c.tag != tagInt or c.val != ins.a:
          vm.fail = true
      else:
        discard vm.pushCellToHeap(WamCell(tag: tagInt, val: ins.a))
      vm.s += 1

    of opUnifyVoid:
      if vm.mode == wmRead:
        vm.s += ins.a
      else:
        for _ in 0 ..< ins.a:
          discard vm.pushCellToHeap(WamCell(tag: tagRef, val: vm.h))
        vm.s += ins.a

    of opAllocate:
      let newE = vm.stkTop()
      vm.store[newE + 0] = WamCell(tag: tagInt, val: vm.e)
      vm.store[newE + 1] = WamCell(tag: tagInt, val: vm.cp)
      vm.store[newE + 2] = WamCell(tag: tagInt, val: ins.a)
      for i in 0 ..< ins.a:
        let ya = newE + 3 + i
        vm.store[ya] = WamCell(tag: tagRef, val: ya)
      vm.e = newE

    of opDeallocate:
      vm.cp = vm.store[vm.e + 1].val
      vm.e = vm.store[vm.e + 0].val

    of opCall:
      vm.cp = nextP
      vm.numArgs = ins.b
      vm.b0 = vm.b
      nextP = ins.a

    of opExecute:
      vm.numArgs = ins.b
      vm.b0 = vm.b
      nextP = ins.a

    of opProceed:
      if vm.cp < 0:
        vm.halted = true
        return true
      nextP = vm.cp

    of opTryMeElse:
      let newB = vm.stkTop()
      let n = vm.numArgs
      vm.store[newB + 0] = WamCell(tag: tagInt, val: n)
      vm.store[newB + 1] = WamCell(tag: tagInt, val: vm.e)
      vm.store[newB + 2] = WamCell(tag: tagInt, val: vm.cp)
      vm.store[newB + 3] = WamCell(tag: tagInt, val: vm.b)
      vm.store[newB + 4] = WamCell(tag: tagInt, val: ins.a)
      vm.store[newB + 5] = WamCell(tag: tagInt, val: vm.tr)
      vm.store[newB + 6] = WamCell(tag: tagInt, val: vm.h)
      vm.store[newB + 7] = WamCell(tag: tagInt, val: vm.b0)
      for i in 0 ..< n:
        vm.store[newB + 8 + i] = vm.x[i]
      vm.b = newB
      vm.hb = vm.h

    of opRetryMeElse:
      let n = vm.store[vm.b + 0].val
      vm.numArgs = n
      for i in 0 ..< n:
        vm.x[i] = vm.store[vm.b + 8 + i]
      vm.e = vm.store[vm.b + 1].val
      vm.cp = vm.store[vm.b + 2].val
      vm.store[vm.b + 4] = WamCell(tag: tagInt, val: ins.a)
      let savedTr = vm.store[vm.b + 5].val
      vm.unwindTrail(savedTr, vm.tr)
      vm.tr = savedTr
      vm.h = vm.store[vm.b + 6].val
      vm.hb = vm.h
      vm.b0 = vm.store[vm.b + 7].val

    of opTrustMe:
      let n = vm.store[vm.b + 0].val
      vm.numArgs = n
      for i in 0 ..< n:
        vm.x[i] = vm.store[vm.b + 8 + i]
      vm.e = vm.store[vm.b + 1].val
      vm.cp = vm.store[vm.b + 2].val
      let savedTr = vm.store[vm.b + 5].val
      vm.unwindTrail(savedTr, vm.tr)
      vm.tr = savedTr
      vm.h = vm.store[vm.b + 6].val
      vm.b0 = vm.store[vm.b + 7].val
      vm.b = vm.store[vm.b + 3].val
      if vm.b >= 0:
        vm.hb = vm.store[vm.b + 6].val
      else:
        vm.hb = 0

    of opTry:
      let newB = vm.stkTop()
      let n = vm.numArgs
      vm.store[newB + 0] = WamCell(tag: tagInt, val: n)
      vm.store[newB + 1] = WamCell(tag: tagInt, val: vm.e)
      vm.store[newB + 2] = WamCell(tag: tagInt, val: vm.cp)
      vm.store[newB + 3] = WamCell(tag: tagInt, val: vm.b)
      vm.store[newB + 4] = WamCell(tag: tagInt, val: nextP)
      vm.store[newB + 5] = WamCell(tag: tagInt, val: vm.tr)
      vm.store[newB + 6] = WamCell(tag: tagInt, val: vm.h)
      vm.store[newB + 7] = WamCell(tag: tagInt, val: vm.b0)
      for i in 0 ..< n:
        vm.store[newB + 8 + i] = vm.x[i]
      vm.b = newB
      vm.hb = vm.h
      nextP = ins.a

    of opRetry:
      let n = vm.store[vm.b + 0].val
      vm.numArgs = n
      for i in 0 ..< n:
        vm.x[i] = vm.store[vm.b + 8 + i]
      vm.e = vm.store[vm.b + 1].val
      vm.cp = vm.store[vm.b + 2].val
      vm.store[vm.b + 4] = WamCell(tag: tagInt, val: nextP)
      let savedTr = vm.store[vm.b + 5].val
      vm.unwindTrail(savedTr, vm.tr)
      vm.tr = savedTr
      vm.h = vm.store[vm.b + 6].val
      vm.hb = vm.h
      vm.b0 = vm.store[vm.b + 7].val
      nextP = ins.a

    of opTrust:
      let n = vm.store[vm.b + 0].val
      vm.numArgs = n
      for i in 0 ..< n:
        vm.x[i] = vm.store[vm.b + 8 + i]
      vm.e = vm.store[vm.b + 1].val
      vm.cp = vm.store[vm.b + 2].val
      let savedTr = vm.store[vm.b + 5].val
      vm.unwindTrail(savedTr, vm.tr)
      vm.tr = savedTr
      vm.h = vm.store[vm.b + 6].val
      vm.b0 = vm.store[vm.b + 7].val
      vm.b = vm.store[vm.b + 3].val
      if vm.b >= 0:
        vm.hb = vm.store[vm.b + 6].val
      else:
        vm.hb = 0
      nextP = ins.a

    of opNeckCut:
      if vm.b > vm.b0:
        vm.b = vm.b0
        vm.hb = if vm.b >= 0: vm.store[vm.b + 6].val else: 0

    of opGetLevel:
      vm.store[vm.yAddr(ins.a)] = WamCell(tag: tagInt, val: vm.b0)

    of opCut:
      let targetB = vm.store[vm.yAddr(ins.a)].val
      if vm.b > targetB:
        vm.b = targetB
        vm.hb = if vm.b >= 0: vm.store[vm.b + 6].val else: 0

    of opSwitchOnTerm:
      let c = vm.derefCell(vm.x[0])
      var target = -1'i32
      case c.tag
      of tagRef: target = ins.a
      of tagCon: target = ins.b
      of tagInt: target = ins.c
      of tagLis: target = ins.d
      of tagStr: target = ins.e
      of tagFnc: target = -1
      if target < 0:
        vm.fail = true
      else:
        nextP = target

    of opBuiltinAdd:
      let c1 = vm.derefCell(vm.x[ins.a])
      let c2 = vm.derefCell(vm.x[ins.b])
      if c1.tag == tagInt and c2.tag == tagInt:
        let sumC = WamCell(tag: tagInt, val: c1.val + c2.val)
        let a1 = vm.pushCellToHeap(vm.x[ins.c])
        let a2 = vm.pushCellToHeap(sumC)
        if not vm.unify(a1, a2): vm.fail = true
      else:
        vm.fail = true

    of opBuiltinSub:
      let c1 = vm.derefCell(vm.x[ins.a])
      let c2 = vm.derefCell(vm.x[ins.b])
      if c1.tag == tagInt and c2.tag == tagInt:
        let diffC = WamCell(tag: tagInt, val: c1.val - c2.val)
        let a1 = vm.pushCellToHeap(vm.x[ins.c])
        let a2 = vm.pushCellToHeap(diffC)
        if not vm.unify(a1, a2): vm.fail = true
      else:
        vm.fail = true

    of opBuiltinNeq:
      let c1 = vm.derefCell(vm.x[ins.a])
      let c2 = vm.derefCell(vm.x[ins.b])
      if c1.tag == c2.tag and c1.val == c2.val and (c1.tag == tagCon or c1.tag == tagInt):
        vm.fail = true

    of opBuiltinLt:
      let c1 = vm.derefCell(vm.x[ins.a])
      let c2 = vm.derefCell(vm.x[ins.b])
      if c1.tag != tagInt or c2.tag != tagInt or c1.val >= c2.val:
        vm.fail = true

    of opBuiltinAbsDiffNeq:
      let c1 = vm.derefCell(vm.x[ins.a])
      let c2 = vm.derefCell(vm.x[ins.b])
      let cd = vm.derefCell(vm.x[ins.c])
      if c1.tag != tagInt or c2.tag != tagInt or cd.tag != tagInt:
        vm.fail = true
      else:
        let diff = if c1.val >= c2.val: c1.val - c2.val else: c2.val - c1.val
        if diff == cd.val or c1.val == c2.val:
          vm.fail = true

    of opRecordSolution:
      vm.solCount += 1
      vm.solHash = vm.hashTermRec(vm.x[ins.a], vm.solHash, 0)

    of opFail:
      vm.fail = true

    of opHalt:
      vm.halted = true
      return true

    vm.p = nextP

  vm.halted
