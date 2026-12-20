{.push checks: off.}

type
  Graph* = object
    n*: int32
    m*: int32
    edgeU*: seq[int32]
    edgeV*: seq[int32]
    head*: seq[int32]
    adj*: seq[int32]

  BipartiteResult* = object
    isBipartite*: bool
    oddCycle*: seq[int32]
    side*: seq[int32]
    cutEdges*: uint32
    swapCount*: uint32

proc simd_eval_cut_edges(edgeU, edgeV, side: ptr int32, m: int32): uint32 {.importc.}
proc simd_hash_partition*(side: ptr int32, n: int32): uint32 {.importc.}

proc buildCsr*(n: int32, edgeU, edgeV: seq[int32]): Graph =
  let m = int32(edgeU.len)
  var head = newSeq[int32](n + 1)
  for i in 0 ..< m:
    head[edgeU[i] + 1] += 1
    head[edgeV[i] + 1] += 1
  for i in 1 .. n:
    head[i] += head[i - 1]
  var pos = newSeq[int32](n)
  for i in 0 ..< n:
    pos[i] = head[i]
  var adj = newSeq[int32](m * 2)
  for i in 0 ..< m:
    let u = edgeU[i]
    let v = edgeV[i]
    adj[pos[u]] = v
    pos[u] += 1
    adj[pos[v]] = u
    pos[v] += 1
  Graph(n: n, m: m, edgeU: edgeU, edgeV: edgeV, head: head, adj: adj)

proc hasEdge*(g: Graph, u, v: int32): bool =
  let e0 = g.head[u]
  let e1 = g.head[u + 1]
  for e in e0 ..< e1:
    if g.adj[e] == v:
      return true
  false

proc extractOddCycle(u, v: int32, parent, depth: openArray[int32]): seq[int32] =
  var leftPath: seq[int32] = @[]
  var rightPath: seq[int32] = @[]
  var a = u
  var b = v
  while depth[a] > depth[b]:
    leftPath.add(a)
    a = parent[a]
  while depth[b] > depth[a]:
    rightPath.add(b)
    b = parent[b]
  while a != b:
    leftPath.add(a)
    rightPath.add(b)
    a = parent[a]
    b = parent[b]
  leftPath.add(a)
  # Append rightPath in reverse so cycle is u -> ... -> lca -> ... -> v
  for i in countdown(rightPath.len - 1, 0):
    leftPath.add(rightPath[i])
  leftPath

proc checkBipartiteAndMaxCut*(g: Graph): BipartiteResult =
  let n = g.n
  var color = newSeq[int32](n)
  var parent = newSeq[int32](n)
  var depth = newSeq[int32](n)
  var queue = newSeq[int32](n)
  for i in 0 ..< n:
    color[i] = -1
    parent[i] = -1

  var isBip = true
  var witness: seq[int32] = @[]

  for root in 0'i32 ..< n:
    if color[root] != -1:
      continue
    var qh = 0'i32
    var qt = 0'i32
    color[root] = 0
    depth[root] = 0
    parent[root] = -1
    queue[qt] = root
    qt += 1

    while qh < qt:
      let u = queue[qh]
      qh += 1
      let cu = color[u]
      let du = depth[u]
      let e0 = g.head[u]
      let e1 = g.head[u + 1]
      for e in e0 ..< e1:
        let v = g.adj[e]
        if color[v] == -1:
          color[v] = cu xor 1
          parent[v] = u
          depth[v] = du + 1
          queue[qt] = v
          qt += 1
        elif color[v] == cu and isBip:
          isBip = false
          witness = extractOddCycle(u, v, parent, depth)

  # Initialize partition from BFS 2-coloring parity (optimal when bipartite, strong warm start otherwise)
  var side = newSeq[int32](n)
  for i in 0 ..< n:
    side[i] = color[i] and 1

  # Compute per-vertex internal vs external neighbor balance: gain = same_side - opp_side
  var gain = newSeq[int32](n)
  for u in 0'i32 ..< n:
    var gval = 0'i32
    let su = side[u]
    let e0 = g.head[u]
    let e1 = g.head[u + 1]
    for e in e0 ..< e1:
      let v = g.adj[e]
      if side[v] == su:
        gval += 1
      else:
        gval -= 1
    gain[u] = gval

  # Greedy local-swap Max-Cut refiner (always picks highest positive gain vertex until local optimum)
  var swaps = 0'u32
  var iter = 0
  let maxIters = int(n) * 8
  while iter < maxIters:
    iter += 1
    var bestU = -1'i32
    var bestGain = 0'i32
    for u in 0'i32 ..< n:
      if gain[u] > bestGain:
        bestGain = gain[u]
        bestU = u
    if bestU < 0:
      break
    let oldSide = side[bestU]
    side[bestU] = oldSide xor 1
    gain[bestU] = -gain[bestU]
    swaps += 1'u32
    let e0 = g.head[bestU]
    let e1 = g.head[bestU + 1]
    for e in e0 ..< e1:
      let v = g.adj[e]
      if side[v] == oldSide:
        # v was on same side as bestU's oldSide, now opposite -> v's same-side count drops by 1 (gain drops by 2)
        gain[v] -= 2
      else:
        # v was on opposite side, now same side -> gain increases by 2
        gain[v] += 2

  let cutEdges = simd_eval_cut_edges(
    unsafeAddr g.edgeU[0],
    unsafeAddr g.edgeV[0],
    unsafeAddr side[0],
    g.m
  )

  BipartiteResult(
    isBipartite: isBip,
    oddCycle: witness,
    side: side,
    cutEdges: cutEdges,
    swapCount: swaps
  )
