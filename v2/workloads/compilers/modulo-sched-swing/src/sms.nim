{.push checks: off.}

import ddg

const
  MaxCycles* = 96
  MaxSlots* = 2 # max units per resource class
  MveSlots* = 8

type
  SMSPlan* = object
    success*: bool
    ii*: int32
    maxStage*: int32
    sched*: array[MaxNodes, int32]
    order*: array[MaxNodes, int32]
    asap*: array[MaxNodes, int32]
    alap*: array[MaxNodes, int32]
    regPressure*: int32
    prologueCycles*: int32
    epilogueCycles*: int32

proc computeASAPALAP(g: var LoopDDG, asap, alap: var array[MaxNodes, int32]) =
  for i in 0 ..< g.nNodes:
    asap[i] = 0
  # Longest path over distance-0 edges
  for step in 0 ..< g.nNodes:
    var chg = false
    for e in 0 ..< g.nEdges:
      let ed = g.edges[e]
      if ed.dist == 0:
        let cand = asap[ed.u] + ed.lat
        if cand > asap[ed.v]:
          asap[ed.v] = cand
          chg = true
    if not chg:
      break

  var maxEnd: int32 = 0
  for i in 0 ..< g.nNodes:
    let fin = asap[i] + g.nodes[i].lat
    if fin > maxEnd:
      maxEnd = fin

  for i in 0 ..< g.nNodes:
    alap[i] = maxEnd - g.nodes[i].lat

  for step in 0 ..< g.nNodes:
    var chg = false
    for e in 0 ..< g.nEdges:
      let ed = g.edges[e]
      if ed.dist == 0:
        let cand = alap[ed.v] - ed.lat
        if cand < alap[ed.u]:
          alap[ed.u] = cand
          chg = true
    if not chg:
      break

# Swing node ordering (Llosa et al.): alternates traversing successors and predecessors
# of the already-placed partial order, prioritizing low-mobility / high-ASAP nodes.
proc computeSwingOrder(g: var LoopDDG, asap, alap: array[MaxNodes, int32], order: var array[MaxNodes, int32]) =
  var placed: array[MaxNodes, bool]
  for i in 0 ..< g.nNodes:
    placed[i] = false

  var outIdx: int32 = 0
  var dirDown = true

  while outIdx < g.nNodes:
    var bestNode: int32 = -1
    var bestScore: int32 = -0x7FFFFFFF

    for u in 0 ..< g.nNodes:
      if placed[u]:
        continue
      var hasPlacedPred = false
      var hasPlacedSucc = false
      var allPredsPlaced = true
      var allSuccsPlaced = true
      for e in 0 ..< g.nEdges:
        let ed = g.edges[e]
        if ed.v == u and ed.dist == 0:
          if placed[ed.u]:
            hasPlacedPred = true
          else:
            allPredsPlaced = false
        if ed.u == u and ed.dist == 0:
          if placed[ed.v]:
            hasPlacedSucc = true
          else:
            allSuccsPlaced = false

      let mob = alap[u] - asap[u]
      var score = (100 - mob) * 8 - asap[u]
      if allPredsPlaced:
        score += 30000
      if dirDown and allPredsPlaced and hasPlacedPred:
        score += 20000
      elif (not dirDown) and allSuccsPlaced and hasPlacedSucc:
        score += 20000
      elif dirDown and hasPlacedPred:
        score += 5000
      elif (not dirDown) and hasPlacedSucc:
        score += 5000

      if score > bestScore:
        bestScore = score
        bestNode = u

    order[outIdx] = bestNode
    placed[bestNode] = true
    outIdx += 1
    dirDown = not dirDown

proc tryScheduleAtII(g: var LoopDDG, ii: int32, order: array[MaxNodes, int32], sched: var array[MaxNodes, int32]): bool =
  var mrt: array[MaxII, array[NumResClasses, int32]]
  var placed: array[MaxNodes, bool]
  for t in 0 ..< ii:
    for r in 0 ..< NumResClasses:
      mrt[t][r] = 0
  for i in 0 ..< g.nNodes:
    placed[i] = false
    sched[i] = 0

  for idx in 0 ..< g.nNodes:
    let u = order[idx]
    var early: int32 = -1000000
    var late: int32 = 1000000
    var hasPred = false
    var hasSucc = false

    for e in 0 ..< g.nEdges:
      let ed = g.edges[e]
      if ed.v == u and placed[ed.u]:
        hasPred = true
        let c = sched[ed.u] + ed.lat - ed.dist * ii
        if c > early:
          early = c
      if ed.u == u and placed[ed.v]:
        hasSucc = true
        let c = sched[ed.v] - ed.lat + ed.dist * ii
        if c < late:
          late = c

    var chosen: int32 = -1
    var found = false
    let resIdx = ord(g.nodes[u].res)
    let cap = g.resUnits[resIdx]

    if not hasPred and not hasSucc:
      early = 0
      late = ii - 1
      for t in early .. (early + ii - 1):
        let slot = ((t mod ii) + ii) mod ii
        if mrt[slot][resIdx] < cap:
          chosen = t
          found = true
          break
    elif hasPred and not hasSucc:
      let startT = early
      for step in 0 ..< ii:
        let t = startT + step
        if t > late:
          break
        let slot = ((t mod ii) + ii) mod ii
        if mrt[slot][resIdx] < cap:
          chosen = t
          found = true
          break
    elif hasSucc and not hasPred:
      let startT = late
      for step in 0 ..< ii:
        let t = startT - step
        if t < early:
          break
        let slot = ((t mod ii) + ii) mod ii
        if mrt[slot][resIdx] < cap:
          chosen = t
          found = true
          break
    else:
      # Doubly constrained [early, late]
      if early <= late:
        var t = early
        var steps: int32 = 0
        while t <= late and steps < ii:
          let slot = ((t mod ii) + ii) mod ii
          if mrt[slot][resIdx] < cap:
            chosen = t
            found = true
            break
          t += 1
          steps += 1

    if not found:
      return false
    sched[u] = chosen
    placed[u] = true
    let slot = ((chosen mod ii) + ii) mod ii
    mrt[slot][resIdx] += 1

  # Normalize schedule so minimum cycle >= 0
  var minT = sched[0]
  for i in 1 ..< g.nNodes:
    if sched[i] < minT:
      minT = sched[i]
  if minT != 0:
    for i in 0 ..< g.nNodes:
      sched[i] -= minT

  # Verify all dependence constraints formally
  for e in 0 ..< g.nEdges:
    let ed = g.edges[e]
    if sched[ed.v] - sched[ed.u] < ed.lat - ed.dist * ii:
      return false
  true

proc runSwingModuloSchedule*(g: var LoopDDG): SMSPlan =
  var plan: SMSPlan
  g.computeMII()
  computeASAPALAP(g, plan.asap, plan.alap)
  computeSwingOrder(g, plan.asap, plan.alap, plan.order)

  for candII in g.mii ..< MaxII:
    if tryScheduleAtII(g, candII, plan.order, plan.sched):
      plan.success = true
      plan.ii = candII
      var maxSt: int32 = 0
      for i in 0 ..< g.nNodes:
        let st = plan.sched[i] div candII
        if st > maxSt:
          maxSt = st
      plan.maxStage = maxSt
      plan.prologueCycles = maxSt * candII
      plan.epilogueCycles = maxSt * candII

      # Compute cyclic register pressure across steady-state kernel cycles [0 .. II-1]
      var maxLive: int32 = 0
      for c in 0 ..< candII:
        var live: int32 = 0
        for i in 0 ..< g.nNodes:
          # Lifetime starts at sched[i] and ends at max consumer use
          var lastUse = plan.sched[i] + g.nodes[i].lat
          for e in 0 ..< g.nEdges:
            let ed = g.edges[e]
            if ed.u == i:
              let useT = plan.sched[ed.v] + ed.dist * candII
              if useT > lastUse:
                lastUse = useT
          let span = lastUse - plan.sched[i]
          # Number of overlapping iterations of value i alive at modulo cycle c
          let overlaps = (span + candII - 1) div candII
          live += overlaps
        if live > maxLive:
          maxLive = live
      plan.regPressure = maxLive
      return plan

  plan.success = false
  plan

proc evalOp(op: LoopOp, v0, v1, imm: int32, arrA, arrB: array[32, int32], iter: int32): int32 =
  case op
  of loLoadA:
    arrA[(iter + imm) and 31]
  of loLoadB:
    arrB[(iter + imm) and 31]
  of loConst:
    imm
  of loAdd:
    v0 + v1
  of loSub:
    v0 - v1
  of loMul:
    v0 * v1
  of loXor:
    v0 xor v1
  of loShr:
    v0 shr (v1 and 7)
  of loStoreOut:
    v0

# Verifies bit-exact equivalence between sequential loop execution and SMS prologue/kernel/epilogue schedule.
proc verifySMSSchedule*(g: var LoopDDG, plan: SMSPlan, arrA, arrB: array[32, int32], nIters: int32, outSeq, outPipe: var array[32, int32]): bool =
  if not plan.success:
    return false

  # 1. Sequential reference execution
  var seqVals: array[32, array[MaxNodes, int32]]
  for k in 0 ..< nIters:
    for u in 0 ..< g.nNodes:
      let nd = g.nodes[u]
      var v0: int32 = 0
      var v1: int32 = 0
      if nd.src0 >= 0:
        if k - nd.dist0 < 0:
          v0 = nd.imm
        else:
          v0 = seqVals[k - nd.dist0][nd.src0]
      if nd.src1 >= 0:
        if k - nd.dist1 < 0:
          v1 = nd.imm
        else:
          v1 = seqVals[k - nd.dist1][nd.src1]
      let res = evalOp(nd.op, v0, v1, nd.imm, arrA, arrB, k)
      seqVals[k][u] = res
      if nd.op == loStoreOut:
        outSeq[k] = res

  # 2. Cycle-by-cycle SMS pipelined execution (Prologue + Kernel + Epilogue) using rotating buffers
  var rotRegs: array[MaxNodes, array[MveSlots, int32]]
  var maxSched: int32 = 0
  for u in 0 ..< g.nNodes:
    if plan.sched[u] > maxSched:
      maxSched = plan.sched[u]

  let endCycle = (nIters - 1) * plan.ii + maxSched
  for t in 0 .. endCycle:
    for u in 0 ..< g.nNodes:
      let off = t - plan.sched[u]
      if off >= 0 and (off mod plan.ii) == 0:
        let k = off div plan.ii
        if k >= 0 and k < nIters:
          let nd = g.nodes[u]
          var v0: int32 = 0
          var v1: int32 = 0
          if nd.src0 >= 0:
            if k - nd.dist0 < 0:
              v0 = nd.imm
            else:
              v0 = rotRegs[nd.src0][(k - nd.dist0) and (MveSlots - 1)]
          if nd.src1 >= 0:
            if k - nd.dist1 < 0:
              v1 = nd.imm
            else:
              v1 = rotRegs[nd.src1][(k - nd.dist1) and (MveSlots - 1)]
          let res = evalOp(nd.op, v0, v1, nd.imm, arrA, arrB, k)
          rotRegs[u][k and (MveSlots - 1)] = res
          if nd.op == loStoreOut:
            outPipe[k] = res

  for k in 0 ..< nIters:
    if outSeq[k] != outPipe[k]:
      return false
  true
