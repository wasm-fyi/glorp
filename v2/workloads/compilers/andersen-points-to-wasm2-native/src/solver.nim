{.push checks: off.}

import bitset
import constraints
import scc

type
  SolverStats* = object
    iterations*: uint32
    edgesAdded*: uint32
    collapsedScc*: uint32
    callsResolved*: uint32

var
  wlQueue: array[MAX_VARS * 4, uint32]
  wlInQueue: array[MAX_VARS, uint8]
  wlHead: int32
  wlTail: int32
  callBoundBit: array[MAX_CALLS * 2, uint64]

proc enqueueVar(vIn: uint32) =
  let v = findRep(vIn)
  if wlInQueue[v] == 0:
    wlInQueue[v] = 1
    wlQueue[wlTail] = v
    wlTail = (wlTail + 1) mod int32(MAX_VARS * 4)

proc propagateFieldGep(dst: var SparseBitset, src: SparseBitset, offset: uint32): bool =
  if offset == 0'u32:
    return sbUnion(dst, src)
  var objs: array[MAX_OBJS, uint32]
  let cnt = sbExtract(src, objs)
  var changed = false
  for i in 0 ..< cnt:
    let o = objs[i]
    if o < gSys.numObjs and offset < uint32(gSys.objFieldSpan[o]):
      if sbSet(dst, o + offset):
        changed = true
  changed

proc solveAndersen*(): SolverStats =
  resetBitsetPool()
  ufInit(gSys.numVars)
  wlHead = 0
  wlTail = 0
  for i in 0 ..< int(gSys.numVars):
    wlInQueue[i] = 0
  for i in 0 ..< MAX_CALLS * 2:
    callBoundBit[i] = 0'u64

  var stats: SolverStats

  # 1. Populate initial constraints & graph edges
  for ci in 0 ..< gSys.numConstraints:
    let c = gSys.constraints[ci]
    case c.kind
    of ckAddrOf:
      if sbSet(gUf.pts[c.lhs], c.rhs):
        enqueueVar(c.lhs)
    of ckCopy:
      if addCopyEdge(c.rhs, c.lhs):
        stats.edgesAdded += 1
    of ckGep:
      addGepEdge(c.rhs, c.lhs, c.offset)
    of ckLoad:
      addComplexEdge(c.rhs, ekLoad, c.lhs, 0)
    of ckStore:
      addComplexEdge(c.lhs, ekStore, c.rhs, 0)

  for callIdx in 0 ..< gSys.numCalls:
    let ic = gSys.calls[callIdx]
    addComplexEdge(ic.fpVar, ekCall, uint32(callIdx), 0)

  # 2. Initial Tarjan SCC collapse over copy graph before propagation
  discard tarjanCollapseCopyCycles(gSys.numVars, enqueueVar)

  # Seed worklist with any variables that already have non-empty points-to sets
  for v in 0'u32 ..< gSys.numVars:
    let r = findRep(v)
    if r == v and not sbEmpty(gUf.pts[r]):
      enqueueVar(r)

  # 3. Worklist propagation with online Load/Store/Call instantiation & LCD SCC collapsing
  var tmpObjs: array[MAX_OBJS, uint32]
  var lcdCooldown = 0'u32

  while wlHead != wlTail:
    let v = wlQueue[wlHead]
    wlHead = (wlHead + 1) mod int32(MAX_VARS * 4)
    wlInQueue[v] = 0

    let rv = findRep(v)
    if rv != v:
      continue

    stats.iterations += 1
    if (stats.iterations and 63'u32) == 0'u32:
      discard tarjanCollapseCopyCycles(gSys.numVars, enqueueVar)

    let vNow = findRep(rv)
    let nObjs = sbExtract(gUf.pts[vNow], tmpObjs)

    # Complex constraints triggered by objects in pts(vNow)
    var ce = gSys.headComplex[vNow]
    while ce >= 0:
      let kind = gSys.edges[ce].kind
      let tgt = gSys.edges[ce].target
      if kind == ekLoad:
        let dst = findRep(tgt)
        for oi in 0 ..< nObjs:
          let objVar = findRep(tmpObjs[oi])
          if addCopyEdge(objVar, dst):
            stats.edgesAdded += 1
            enqueueVar(objVar)
      elif kind == ekStore:
        let src = findRep(tgt)
        for oi in 0 ..< nObjs:
          let objVar = findRep(tmpObjs[oi])
          if addCopyEdge(src, objVar):
            stats.edgesAdded += 1
            enqueueVar(src)
      elif kind == ekCall:
        let callIdx = int(tgt)
        let ic = gSys.calls[callIdx]
        for oi in 0 ..< nObjs:
          let o = tmpObjs[oi]
          if o < gSys.numObjs and gSys.isFuncObj[o] != 0:
            let fid = int(gSys.funcIdxOfObj[o])
            if fid >= 0:
              let wordIdx = callIdx * 2 + (fid shr 6)
              let mask = 1'u64 shl (fid and 63)
              if (callBoundBit[wordIdx] and mask) == 0'u64:
                callBoundBit[wordIdx] = callBoundBit[wordIdx] or mask
                stats.callsResolved += 1
                let sig = gSys.funcs[fid]
                let a0 = findRep(ic.arg0)
                let p0 = findRep(sig.param0)
                if addCopyEdge(a0, p0):
                  stats.edgesAdded += 1
                  enqueueVar(a0)
                let a1 = findRep(ic.arg1)
                let p1 = findRep(sig.param1)
                if addCopyEdge(a1, p1):
                  stats.edgesAdded += 1
                  enqueueVar(a1)
                let fret = findRep(sig.retVar)
                let cret = findRep(ic.retVar)
                if addCopyEdge(fret, cret):
                  stats.edgesAdded += 1
                  enqueueVar(fret)
      ce = gSys.edges[ce].next

    # Copy edges: vNow -> dst
    var e = gSys.headCopy[vNow]
    while e >= 0:
      let nxt = gSys.edges[e].next
      let dst = findRep(gSys.edges[e].target)
      if dst != vNow:
        if sbUnion(gUf.pts[dst], gUf.pts[vNow]):
          enqueueVar(dst)
        elif lcdCooldown == 0'u32 and sbEquals(gUf.pts[vNow], gUf.pts[dst]):
          if tryLazyCycleCollapse(vNow, dst, enqueueVar):
            lcdCooldown = 4
            break
      e = nxt

    if lcdCooldown > 0'u32:
      lcdCooldown -= 1

    # Field-sensitive GEP edges: vNow --(+off)--> dst
    let vAfter = findRep(vNow)
    var ge = gSys.headGep[vAfter]
    while ge >= 0:
      let dst = findRep(gSys.edges[ge].target)
      if propagateFieldGep(gUf.pts[dst], gUf.pts[vAfter], gSys.edges[ge].aux):
        enqueueVar(dst)
      ge = gSys.edges[ge].next

  # Final SCC pass on copy graph
  discard tarjanCollapseCopyCycles(gSys.numVars, enqueueVar)
  stats.collapsedScc = gUf.collapsedCount
  stats

proc verifyFixpoint*(): bool =
  var objs: array[MAX_OBJS, uint32]
  for ci in 0 ..< gSys.numConstraints:
    let c = gSys.constraints[ci]
    let rl = findRep(c.lhs)
    let rr = findRep(c.rhs)
    case c.kind
    of ckAddrOf:
      if not sbTest(gUf.pts[rl], c.rhs): return false
    of ckCopy:
      if not sbSubset(gUf.pts[rr], gUf.pts[rl]): return false
    of ckGep:
      let cnt = sbExtract(gUf.pts[rr], objs)
      for i in 0 ..< cnt:
        let o = objs[i]
        if o < gSys.numObjs and c.offset < uint32(gSys.objFieldSpan[o]):
          if not sbTest(gUf.pts[rl], o + c.offset): return false
    of ckLoad:
      let cnt = sbExtract(gUf.pts[rr], objs)
      for i in 0 ..< cnt:
        let ro = findRep(objs[i])
        if not sbSubset(gUf.pts[ro], gUf.pts[rl]): return false
    of ckStore:
      let cnt = sbExtract(gUf.pts[rl], objs)
      for i in 0 ..< cnt:
        let ro = findRep(objs[i])
        if not sbSubset(gUf.pts[rr], gUf.pts[ro]): return false

  for callIdx in 0 ..< gSys.numCalls:
    let ic = gSys.calls[callIdx]
    let rfp = findRep(ic.fpVar)
    let cnt = sbExtract(gUf.pts[rfp], objs)
    for i in 0 ..< cnt:
      let o = objs[i]
      if o < gSys.numObjs and gSys.isFuncObj[o] != 0:
        let sig = gSys.funcs[int(gSys.funcIdxOfObj[o])]
        if not sbSubset(gUf.pts[findRep(ic.arg0)], gUf.pts[findRep(sig.param0)]): return false
        if not sbSubset(gUf.pts[findRep(ic.arg1)], gUf.pts[findRep(sig.param1)]): return false
        if not sbSubset(gUf.pts[findRep(sig.retVar)], gUf.pts[findRep(ic.retVar)]): return false
  true
