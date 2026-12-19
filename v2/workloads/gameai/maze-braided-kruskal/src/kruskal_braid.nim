type
  WallEdge* = object
    u*, v*: int32
    dirU*, dirV*: uint8

  DisjointSet* = object
    parent*: seq[int32]
    rank*: seq[uint8]

  MazeResult* = object
    width*, height*: int
    cells*: seq[uint8]        # bitmask: 1=N, 2=E, 4=S, 8=W open passages
    treeEdges*: int
    braidEdgesAdded*: int
    deadEndsBefore*: int
    deadEndsAfter*: int
    totalHalfDegrees*: int
    shortestPath*: int
    reachableCount*: int

proc simd_maze_metrics(masks: ptr uint8, count: cint, outDead: ptr cint, outDeg2: ptr cint) {.importc.}

proc nextU64(rng: var uint64): uint64 {.inline.} =
  rng += 0x9E3779B97F4A7C15'u64
  var z = rng
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc initDsu(n: int): DisjointSet =
  result.parent = newSeq[int32](n)
  result.rank = newSeq[uint8](n)
  for i in 0 ..< n:
    result.parent[i] = int32(i)

proc findRoot(dsu: var DisjointSet, x: int32): int32 =
  var cur = x
  while dsu.parent[cur] != cur:
    dsu.parent[cur] = dsu.parent[dsu.parent[cur]]
    cur = dsu.parent[cur]
  cur

proc unionSets(dsu: var DisjointSet, a, b: int32): bool =
  let ra = findRoot(dsu, a)
  let rb = findRoot(dsu, b)
  if ra == rb:
    return false
  if dsu.rank[ra] < dsu.rank[rb]:
    dsu.parent[ra] = rb
  elif dsu.rank[ra] > dsu.rank[rb]:
    dsu.parent[rb] = ra
  else:
    dsu.parent[rb] = ra
    dsu.rank[ra] += 1'u8
  true

proc popcount4(m: uint8): int {.inline.} =
  int((m and 1'u8) + ((m shr 1) and 1'u8) + ((m shr 2) and 1'u8) + ((m shr 3) and 1'u8))

proc buildBraidedKruskalMaze*(w, h, braidPct: int, seed: uint64): MazeResult =
  var rng = seed
  let n = w * h
  var cells = newSeq[uint8](n)
  var walls = newSeqOfCap[WallEdge](2 * n)

  for y in 0 ..< h:
    for x in 0 ..< w:
      let u = int32(y * w + x)
      if x + 1 < w:
        walls.add(WallEdge(u: u, v: u + 1, dirU: 2'u8, dirV: 8'u8)) # E <-> W
      if y + 1 < h:
        walls.add(WallEdge(u: u, v: u + int32(w), dirU: 4'u8, dirV: 1'u8)) # S <-> N

  # Fisher-Yates shuffle
  for i in countdown(walls.len - 1, 1):
    let j = int(nextU64(rng) mod uint64(i + 1))
    swap(walls[i], walls[j])

  # Kruskal spanning tree
  var dsu = initDsu(n)
  var treeEdges = 0
  for edge in walls:
    if unionSets(dsu, edge.u, edge.v):
      cells[edge.u] = cells[edge.u] or edge.dirU
      cells[edge.v] = cells[edge.v] or edge.dirV
      treeEdges += 1
      if treeEdges == n - 1:
        break

  var deadBefore: cint = 0
  var degSumBefore: cint = 0
  simd_maze_metrics(addr cells[0], cint(n), addr deadBefore, addr degSumBefore)

  # Braiding pass: selectively open closed walls at dead-end cells (preferring other dead ends)
  var order = newSeq[int32](n)
  for i in 0 ..< n:
    order[i] = int32(i)
  for i in countdown(n - 1, 1):
    let j = int(nextU64(rng) mod uint64(i + 1))
    swap(order[i], order[j])

  var braidAdded = 0
  let dx = [0, 1, 0, -1]
  let dy = [-1, 0, 1, 0]
  let dBit = [1'u8, 2'u8, 4'u8, 8'u8]
  let oppBit = [4'u8, 8'u8, 1'u8, 2'u8]

  for idx in order:
    let m = cells[idx]
    if popcount4(m) != 1:
      continue
    if int(nextU64(rng) mod 100'u64) >= braidPct:
      continue

    let cx = int(idx) mod w
    let cy = int(idx) div w
    var bestDir = -1
    var bestScore = -1
    for d in 0 ..< 4:
      if (m and dBit[d]) != 0'u8:
        continue
      let nx = cx + dx[d]
      let ny = cy + dy[d]
      if nx < 0 or nx >= w or ny < 0 or ny >= h:
        continue
      let nIdx = ny * w + nx
      let nDeg = popcount4(cells[nIdx])
      # Prefer connecting two dead-ends, then straight-through corridor, then general neighbor
      var score = 10 + int(nextU64(rng) and 7'u64)
      if nDeg == 1:
        score += 100
      if ((m and oppBit[d]) != 0'u8):
        score += 20
      if score > bestScore:
        bestScore = score
        bestDir = d

    if bestDir >= 0:
      let nx = cx + dx[bestDir]
      let ny = cy + dy[bestDir]
      let nIdx = ny * w + nx
      cells[idx] = cells[idx] or dBit[bestDir]
      cells[nIdx] = cells[nIdx] or oppBit[bestDir]
      braidAdded += 1

  var deadAfter: cint = 0
  var degSumAfter: cint = 0
  simd_maze_metrics(addr cells[0], cint(n), addr deadAfter, addr degSumAfter)

  # BFS from top-left (0,0) to bottom-right (w-1, h-1) to verify connectivity and path distance
  var dist = newSeq[int32](n)
  for i in 0 ..< n:
    dist[i] = -1'i32
  var queue = newSeq[int32](n)
  var head = 0
  var tail = 0
  dist[0] = 0
  queue[tail] = 0
  tail += 1

  while head < tail:
    let cur = int(queue[head])
    head += 1
    let cx = cur mod w
    let cy = cur div w
    let cm = cells[cur]
    let nextDist = dist[cur] + 1
    for d in 0 ..< 4:
      if (cm and dBit[d]) != 0'u8:
        let nb = (cy + dy[d]) * w + (cx + dx[d])
        if dist[nb] < 0:
          dist[nb] = nextDist
          queue[tail] = int32(nb)
          tail += 1

  MazeResult(
    width: w,
    height: h,
    cells: cells,
    treeEdges: treeEdges,
    braidEdgesAdded: braidAdded,
    deadEndsBefore: int(deadBefore),
    deadEndsAfter: int(deadAfter),
    totalHalfDegrees: int(degSumAfter),
    shortestPath: int(dist[n - 1]),
    reachableCount: tail
  )
