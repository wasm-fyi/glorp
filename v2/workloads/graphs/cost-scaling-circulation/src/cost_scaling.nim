import netgen

proc simd_scale_i64(src, dst: ptr int64, n: int32, factor: int64) {.importc.}
proc simd_shift_i64(arr: ptr int64, n: int32, offset: int64) {.importc.}
proc simd_sum_abs_i64(arr: ptr int64, n: int32): int64 {.importc.}
proc simd_max_abs_i64(arr: ptr int64, n: int32): int64 {.importc.}

type
  ResidualArc = object
    to: int32
    rev: int32
    next: int32
    cap: int64
    origCap: int64
    origCost: int64
    scaledCost: int64

  CirculationResult* = object
    feasible*: bool
    optimal*: bool
    totalCost*: int64
    phases*: int
    pushes*: int64
    relabels*: int64
    arcFlows*: seq[int64]
    potentials*: seq[int64]

proc solveCostScaling*(prob: CirculationProblem): CirculationResult =
  let n = prob.n
  let m = prob.arcs.len
  let totalHalfEdges = 2 * m

  var head = newSeq[int32](n)
  for i in 0 ..< n: head[i] = -1

  var arcs = newSeq[ResidualArc](totalHalfEdges)
  var rawCosts = newSeq[int64](totalHalfEdges)
  var scaledCosts = newSeq[int64](totalHalfEdges)

  for i in 0 ..< m:
    let a = prob.arcs[i]
    let eFwd = int32(2 * i)
    let eRev = int32(2 * i + 1)
    arcs[eFwd] = ResidualArc(
      to: a.v,
      rev: eRev,
      next: head[a.u],
      cap: a.cap,
      origCap: a.cap,
      origCost: a.cost,
      scaledCost: 0,
    )
    head[a.u] = eFwd
    rawCosts[eFwd] = a.cost

    arcs[eRev] = ResidualArc(
      to: a.u,
      rev: eFwd,
      next: head[a.v],
      cap: 0,
      origCap: 0,
      origCost: -a.cost,
      scaledCost: 0,
    )
    head[a.v] = eRev
    rawCosts[eRev] = -a.cost

  # Scale costs by factor S = 2 * n so epsilon <= 1 guarantees global optimality (eps/S < 1/n)
  let scaleFactor = int64(2 * n)
  simd_scale_i64(addr rawCosts[0], addr scaledCosts[0], int32(totalHalfEdges), scaleFactor)
  for i in 0 ..< totalHalfEdges:
    arcs[i].scaledCost = scaledCosts[i]

  let maxScaled = simd_max_abs_i64(addr scaledCosts[0], int32(totalHalfEdges))
  var eps: int64 = 1
  while eps <= maxScaled:
    eps = eps shl 1

  var ex = @(prob.supply)
  var pi = newSeq[int64](n)
  var curArc = newSeq[int32](n)
  var inQueue = newSeq[bool](n)
  var q = newSeq[int32](n + 4)
  var qHead = 0
  var qTail = 0

  var phases = 0
  var totalPushes: int64 = 0
  var totalRelabels: int64 = 0

  template enqueue(node: int32) =
    if ex[node] > 0 and not inQueue[node]:
      inQueue[node] = true
      q[qTail] = node
      qTail += 1
      if qTail >= q.len: qTail = 0

  # Cost-scaling refinement loop
  while eps > 1:
    eps = eps shr 1
    if eps < 1: eps = 1
    phases += 1

    # 1. Saturate all residual arcs with strictly negative reduced cost
    for u in 0 ..< n:
      var e = head[u]
      while e != -1:
        let v = arcs[e].to
        if arcs[e].cap > 0:
          let rc = arcs[e].scaledCost + pi[u] - pi[v]
          if rc < 0:
            let d = arcs[e].cap
            arcs[e].cap = 0
            arcs[arcs[e].rev].cap += d
            ex[u] -= d
            ex[v] += d
            totalPushes += 1
        e = arcs[e].next

    qHead = 0
    qTail = 0
    for u in 0 ..< n:
      inQueue[u] = false
      curArc[u] = head[u]
    for u in 0 ..< n:
      if ex[u] > 0:
        enqueue(int32(u))

    # 2. Discharge active nodes until no positive excess remains
    var guard = 0
    let maxOps = int64(n) * int64(n) * 64 + 100000
    while qHead != qTail:
      let u = q[qHead]
      qHead += 1
      if qHead >= q.len: qHead = 0
      inQueue[u] = false

      while ex[u] > 0:
        guard += 1
        if int64(guard) > maxOps:
          return CirculationResult(feasible: false, optimal: false)

        let e = curArc[u]
        if e != -1:
          let v = arcs[e].to
          if arcs[e].cap > 0 and (arcs[e].scaledCost + pi[u] - pi[v] < 0):
            let d = min(ex[u], arcs[e].cap)
            arcs[e].cap -= d
            arcs[arcs[e].rev].cap += d
            ex[u] -= d
            ex[v] += d
            totalPushes += 1
            enqueue(v)
          else:
            curArc[u] = arcs[e].next
        else:
          # Jump-relabel u: pi[u] = max_{(u,v): cap>0} (pi[v] - scaledCost(u,v)) - eps
          var bestPi = low(int64)
          var scan = head[u]
          while scan != -1:
            if arcs[scan].cap > 0:
              let v = arcs[scan].to
              let cand = pi[v] - arcs[scan].scaledCost
              if cand > bestPi:
                bestPi = cand
            scan = arcs[scan].next
          if bestPi == low(int64):
            # Infeasible excess at node u
            return CirculationResult(feasible: false, optimal: false)
          pi[u] = bestPi - eps
          curArc[u] = head[u]
          totalRelabels += 1

    # Normalize potentials relative to pi[0]
    if pi[0] != 0:
      simd_shift_i64(addr pi[0], int32(n), -pi[0])

    # Early check: if eps == 1, done!
    if eps == 1:
      break

  # Verify flow conservation (ex[v] == 0 everywhere)
  let remExcess = simd_sum_abs_i64(addr ex[0], int32(n))
  if remExcess != 0:
    return CirculationResult(feasible: false, optimal: false)

  # Verify optimality via SPFA negative-cycle check on residual graph with ORIGINAL unscaled costs
  var dist = newSeq[int64](n)
  var cnt = newSeq[int32](n)
  var spfaInQ = newSeq[bool](n)
  var spfaQ = newSeq[int32](n + 4)
  var sh = 0
  var st = 0
  for i in 0 ..< n:
    dist[i] = 0
    cnt[i] = 0
    spfaInQ[i] = true
    spfaQ[st] = int32(i)
    st += 1

  var hasNegCycle = false
  while sh != st:
    let u = spfaQ[sh]
    sh += 1
    if sh >= spfaQ.len: sh = 0
    spfaInQ[u] = false

    var e = head[u]
    while e != -1:
      if arcs[e].cap > 0:
        let v = arcs[e].to
        let nd = dist[u] + arcs[e].origCost
        if nd < dist[v]:
          dist[v] = nd
          cnt[v] += 1
          if int(cnt[v]) >= n:
            hasNegCycle = true
            break
          if not spfaInQ[v]:
            spfaInQ[v] = true
            spfaQ[st] = v
            st += 1
            if st >= spfaQ.len: st = 0
      e = arcs[e].next
    if hasNegCycle:
      break

  # Extract arc flows and total minimum cost
  var arcFlows = newSeq[int64](m)
  var totalCost: int64 = 0
  for i in 0 ..< m:
    let fwd = 2 * i
    let f = arcs[fwd].origCap - arcs[fwd].cap
    arcFlows[i] = f
    totalCost += f * arcs[fwd].origCost

  CirculationResult(
    feasible: true,
    optimal: not hasNegCycle,
    totalCost: totalCost,
    phases: phases,
    pushes: totalPushes,
    relabels: totalRelabels,
    arcFlows: arcFlows,
    potentials: pi,
  )
