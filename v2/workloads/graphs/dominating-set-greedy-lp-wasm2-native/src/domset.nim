{.push checks: off.}

import graph

type
  DomSetResult* = object
    domSize*: int32
    kernelForced*: int32
    twinPruned*: int32
    redundantRemoved*: int32
    dualLowerScaled*: uint64
    valid*: bool
    digest*: uint64

proc sameOpenNeighborhood(g: SensorGraph, u, v: int32): bool =
  if g.adj[u].len != g.adj[v].len:
    return false
  for x in g.adj[u]:
    var found = false
    for y in g.adj[v]:
      if x == y:
        found = true
        break
    if not found:
      return false
  true

proc solveDominatingSet*(g: SensorGraph): DomSetResult =
  let n = g.n
  let maxGain = g.maxDeg + 1
  var inDom = newSeq[bool](n)
  var pruned = newSeq[bool](n)
  var covered = newSeq[bool](n)
  var domCount = newSeq[int32](n)
  var gain = newSeq[int32](n)

  # Intrusive doubly-linked degree buckets for O(1) max-gain lookup
  var bucketHead = newSeq[int32](maxGain + 1)
  var prevNode = newSeq[int32](n)
  var nextNode = newSeq[int32](n)
  var inBucket = newSeq[int32](n)

  for b in 0'i32 .. maxGain:
    bucketHead[b] = -1
  for i in 0'i32 ..< n:
    prevNode[i] = -1
    nextNode[i] = -1
    inBucket[i] = -1

  var topBucket = 0'i32

  template bucketInsert(nodeValue, gainValue: int32) =
    block doBucketInsert:
      let v = nodeValue
      let gval = gainValue
      if gval < 0 or gval > maxGain:
        break doBucketInsert
      let oldHead = bucketHead[gval]
      prevNode[v] = -1
      nextNode[v] = oldHead
      if oldHead != -1:
        prevNode[oldHead] = v
      bucketHead[gval] = v
      inBucket[v] = gval
      if gval > topBucket:
        topBucket = gval

  template bucketRemove(nodeValue: int32) =
    block doBucketRemove:
      let v = nodeValue
      let b = inBucket[v]
      if b == -1:
        break doBucketRemove
      let p = prevNode[v]
      let nx = nextNode[v]
      if p != -1:
        nextNode[p] = nx
      else:
        bucketHead[b] = nx
      if nx != -1:
        prevNode[nx] = p
      prevNode[v] = -1
      nextNode[v] = -1
      inBucket[v] = -1

  template markCovered(nodeValue: int32) =
    block doMarkCovered:
      let w = nodeValue
      if covered[w]:
        break doMarkCovered
      covered[w] = true
      # Decrement gain of w itself and all active neighbors of w
      if not inDom[w] and not pruned[w] and inBucket[w] != -1:
        let ng = gain[w] - 1
        gain[w] = ng
        bucketRemove(w)
        if ng > 0:
          bucketInsert(w, ng)
      for u in g.adj[w]:
        if not inDom[u] and not pruned[u] and inBucket[u] != -1:
          let ng = gain[u] - 1
          gain[u] = ng
          bucketRemove(u)
          if ng > 0:
            bucketInsert(u, ng)

  template addToDom(nodeValue: int32) =
    block doAddToDom:
      let v = nodeValue
      if inDom[v]:
        break doAddToDom
      inDom[v] = true
      bucketRemove(v)
      domCount[v] += 1
      markCovered(v)
      for nb in g.adj[v]:
        domCount[nb] += 1
        markCovered(nb)

  # Initialize gains = |N[v]|
  for v in 0'i32 ..< n:
    let g0 = int32(g.adj[v].len) + 1
    gain[v] = g0
    bucketInsert(v, g0)

  # Kernelization Rule 1 & 2: Isolated vertices and degree-1 leaf reduction
  var kernelForced = 0'i32
  for v in 0'i32 ..< n:
    if g.adj[v].len == 0:
      if not inDom[v]:
        addToDom(v)
        kernelForced += 1
    elif g.adj[v].len == 1 and not covered[v]:
      let support = g.adj[v][0]
      if not inDom[support]:
        addToDom(support)
        kernelForced += 1

  # Kernelization Rule 3: Twin open-neighborhood reduction on low-degree vertices
  var twinPruned = 0'i32
  for u in 0'i32 ..< n:
    if inDom[u] or pruned[u] or g.adj[u].len == 0 or g.adj[u].len > 4:
      continue
    let firstNb = g.adj[u][0]
    for cand in g.adj[firstNb]:
      if cand > u and not inDom[cand] and not pruned[cand]:
        if sameOpenNeighborhood(g, u, cand):
          pruned[cand] = true
          bucketRemove(cand)
          twinPruned += 1

  # Greedy maximum-uncovered-neighbor loop via degree buckets
  while topBucket > 0:
    while topBucket > 0 and bucketHead[topBucket] == -1:
      topBucket -= 1
    if topBucket <= 0:
      break
    let best = bucketHead[topBucket]
    addToDom(best)

  # Fallback for any residual uncovered vertices (e.g., if twin pruning hid last cover)
  for v in 0'i32 ..< n:
    if not covered[v]:
      addToDom(v)

  # Post-pass redundancy pruning: remove v in D if all w in N[v] have domCount[w] >= 2
  var redundantRemoved = 0'i32
  for v in 0'i32 ..< n:
    if not inDom[v]:
      continue
    var canDrop = domCount[v] >= 2
    if canDrop:
      for nb in g.adj[v]:
        if domCount[nb] < 2:
          canDrop = false
          break
    if canDrop:
      inDom[v] = false
      domCount[v] -= 1
      for nb in g.adj[v]:
        domCount[nb] -= 1
      redundantRemoved += 1

  # LP-relaxation dual feasible packing lower bound (scaled by 1_000_000)
  var dualBound = 0'u64
  var dualSlack = newSeq[int64](n)
  for v in 0'i32 ..< n:
    dualSlack[v] = 1_000_000'i64
  for v in 0'i32 ..< n:
    var maxCloseDeg = int32(g.adj[v].len) + 1
    for nb in g.adj[v]:
      let dnb = int32(g.adj[nb].len) + 1
      if dnb > maxCloseDeg:
        maxCloseDeg = dnb
    let step = 1_000_000'i64 div int64(maxCloseDeg)
    var minS = dualSlack[v]
    for nb in g.adj[v]:
      if dualSlack[nb] < minS:
        minS = dualSlack[nb]
    let inc = if step < minS: step else: minS
    if inc > 0:
      dualSlack[v] -= inc
      for nb in g.adj[v]:
        dualSlack[nb] -= inc
      dualBound += uint64(inc)

  var domSize = 0'i32
  var valid = true
  var h = 14695981039346656037'u64
  for v in 0'i32 ..< n:
    if domCount[v] < 1:
      valid = false
    if inDom[v]:
      domSize += 1
      h = fnvMix(h, uint64(v))

  result.domSize = domSize
  result.kernelForced = kernelForced
  result.twinPruned = twinPruned
  result.redundantRemoved = redundantRemoved
  result.dualLowerScaled = dualBound
  result.valid = valid
  result.digest = h
