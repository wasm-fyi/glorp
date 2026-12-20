import types

type
  WorldGrid* = object
    w*: int32
    h*: int32
    # Perceived terrain cost multiplier (1000 = normal, 1800 = mud, >= 1_000_000_000 = blocked)
    perceived*: seq[int64]
    truth*: seq[int64]

proc idx*(g: WorldGrid; x, y: int32): int32 {.inline.} =
  y * g.w + x

proc inBounds*(g: WorldGrid; x, y: int32): bool {.inline.} =
  x >= 0 and x < g.w and y >= 0 and y < g.h

proc edgeCost*(costs: seq[int64]; w, h, ux, uy, vx, vy: int32): int64 {.inline.} =
  let uIdx = uy * w + ux
  let vIdx = vy * w + vx
  let cu = costs[uIdx]
  let cv = costs[vIdx]
  if cu >= INF_COST or cv >= INF_COST:
    return INF_COST
  # Prevent corner cutting across diagonal blocked walls
  if ux != vx and uy != vy:
    if costs[uy * w + vx] >= INF_COST or costs[vy * w + ux] >= INF_COST:
      return INF_COST
    return (cv * 1414'i64) div 1000'i64
  return cv

proc generateScenario*(w, h: int32; scenarioId: int32): WorldGrid =
  let n = int(w * h)
  result.w = w
  result.h = h
  result.perceived = newSeq[int64](n)
  result.truth = newSeq[int64](n)

  for i in 0 ..< n:
    result.perceived[i] = COST_CARD
    result.truth[i] = COST_CARD

  var rng = 0x9E3779B97F4A7C15'u64 xor uint64(scenarioId + 1) * 0xBF58476D1CE4E5B9'u64

  template nextRand(): uint64 =
    rng = rng xor (rng shl 13)
    rng = rng xor (rng shr 7)
    rng = rng xor (rng shl 17)
    rng

  if scenarioId == 0:
    # Multi-wing bunker with static known walls + hidden collapsed bridge doors in truth map
    for y in 0'i32 ..< h:
      for x in 0'i32 ..< w:
        let id = y * w + x
        if x == 0 or y == 0 or x == w - 1 or y == h - 1:
          result.perceived[id] = INF_COST
          result.truth[id] = INF_COST
        elif (x == 20 or x == 42) and (y mod 16 != 8) and (y mod 16 != 9):
          result.perceived[id] = INF_COST
          result.truth[id] = INF_COST
        elif (y == 32) and (x != 10 and x != 31 and x != 52):
          result.perceived[id] = INF_COST
          result.truth[id] = INF_COST
        elif (nextRand() mod 100) < 8:
          result.perceived[id] = 1800'i64
          result.truth[id] = 1800'i64

    # Hidden obstacles discovered when agent approaches: collapse central doorways!
    for dy in -1'i32 .. 2'i32:
      result.truth[(24 + dy) * w + 20] = INF_COST
      result.truth[(40 + dy) * w + 42] = INF_COST
    for dx in -1'i32 .. 1'i32:
      result.truth[32 * w + (31 + dx)] = INF_COST
  else:
    # Cluttered warehouse with static shelves & dynamic hidden crate blockades
    for y in 0'i32 ..< h:
      for x in 0'i32 ..< w:
        let id = y * w + x
        if x == 0 or y == 0 or x == w - 1 or y == h - 1:
          result.perceived[id] = INF_COST
          result.truth[id] = INF_COST
        elif (x mod 10 == 4 or x mod 10 == 5) and (y > 4 and y < h - 5) and (y mod 14 > 3):
          result.perceived[id] = INF_COST
          result.truth[id] = INF_COST
        elif (nextRand() mod 100) < 12:
          let c = if (nextRand() and 1) == 0: 1650'i64 else: 2200'i64
          result.perceived[id] = c
          result.truth[id] = c

    # Hidden dynamic crate blockages scattered across aisles
    for k in 0 ..< 45:
      let rx = 3'i32 + int32(nextRand() mod uint64(w - 6))
      let ry = 3'i32 + int32(nextRand() mod uint64(h - 6))
      if (rx < 7 and ry < 7) or (rx > w - 8 and ry > h - 8):
        continue
      result.truth[ry * w + rx] = INF_COST
      if rx + 1 < w - 1:
        result.truth[ry * w + rx + 1] = INF_COST

  # Guarantee start and goal area clear
  for dy in 0'i32 .. 3'i32:
    for dx in 0'i32 .. 3'i32:
      result.perceived[(2 + dy) * w + (2 + dx)] = COST_CARD
      result.truth[(2 + dy) * w + (2 + dx)] = COST_CARD
      result.perceived[(h - 5 + dy) * w + (w - 5 + dx)] = COST_CARD
      result.truth[(h - 5 + dy) * w + (w - 5 + dx)] = COST_CARD

type
  DijNode = object
    cell: int32
    d: int64

  DijHeap = object
    arr: seq[DijNode]

proc initIndexedMinHeapStub(cap: int): DijHeap =
  result.arr = newSeqOfCap[DijNode](512)

proc len(h: DijHeap): int {.inline.} = h.arr.len

proc push(h: var DijHeap; cell: int32; d: int64) =
  var i = h.arr.len
  h.arr.add(DijNode(cell: cell, d: d))
  while i > 0:
    let p = (i - 1) shr 1
    if h.arr[i].d < h.arr[p].d:
      swap(h.arr[i], h.arr[p])
      i = p
    else:
      break

proc pop(h: var DijHeap): (int32, int64) =
  let top = h.arr[0]
  let last = h.arr.len - 1
  if last > 0:
    h.arr[0] = h.arr[last]
    h.arr.setLen(last)
    var i = 0
    let n = h.arr.len
    while true:
      let l = (i shl 1) + 1
      if l >= n: break
      var best = l
      let r = l + 1
      if r < n and h.arr[r].d < h.arr[l].d: best = r
      if h.arr[best].d < h.arr[i].d:
        swap(h.arr[i], h.arr[best])
        i = best
      else:
        break
  else:
    h.arr.setLen(0)
  result = (top.cell, top.d)

proc referenceShortestPathCost*(g: WorldGrid; sx, sy, gx, gy: int32): int64 =
  ## Ground-truth Dijkstra from goal using current perceived map to verify D* Lite optimality.
  let n = int(g.w * g.h)
  var dist = newSeq[int64](n)
  for i in 0 ..< n:
    dist[i] = INF_COST

  var pq = initIndexedMinHeapStub(n)
  let goalId = gy * g.w + gx
  dist[goalId] = 0
  # Simple min-heap push
  pq.push(goalId, 0)

  while pq.len > 0:
    let (u, d) = pq.pop()
    if d > dist[u]:
      continue
    let ux = u mod g.w
    let uy = u div g.w
    for dir in 0 ..< 8:
      let vx = ux + DX[dir]
      let vy = uy + DY[dir]
      if not g.inBounds(vx, vy):
        continue
      let c = edgeCost(g.perceived, g.w, g.h, vx, vy, ux, uy)
      if c >= INF_COST:
        continue
      let v = vy * g.w + vx
      let nd = d + c
      if nd < dist[v]:
        dist[v] = nd
        pq.push(v, nd)

  result = dist[sy * g.w + sx]
