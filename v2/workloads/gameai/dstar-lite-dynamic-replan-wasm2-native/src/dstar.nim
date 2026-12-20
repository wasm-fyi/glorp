import types, heap, world

type
  DStarLite* = object
    w*: int32
    h*: int32
    startCell*: int32
    goalCell*: int32
    km*: int64
    g*: seq[int64]
    rhs*: seq[int64]
    pq*: IndexedMinHeap
    expansions*: uint64
    replans*: uint64

proc cellX(d: DStarLite; c: int32): int32 {.inline.} = c mod d.w
proc cellY(d: DStarLite; c: int32): int32 {.inline.} = c div d.w

proc calcKey*(d: DStarLite; u: int32): Key {.inline.} =
  let gVal = d.g[u]
  let rVal = d.rhs[u]
  let mn = if gVal < rVal: gVal else: rVal
  let hVal = octileHeuristic(d.cellX(d.startCell), d.cellY(d.startCell), d.cellX(u), d.cellY(u))
  let k1 = if mn >= INF_COST: INF_COST else: mn + hVal + d.km
  result = Key(k1: k1, k2: mn)

proc initDStarLite*(grid: WorldGrid; sx, sy, gx, gy: int32): DStarLite =
  let n = int(grid.w * grid.h)
  result.w = grid.w
  result.h = grid.h
  result.startCell = sy * grid.w + sx
  result.goalCell = gy * grid.w + gx
  result.km = 0
  result.g = newSeq[int64](n)
  result.rhs = newSeq[int64](n)
  for i in 0 ..< n:
    result.g[i] = INF_COST
    result.rhs[i] = INF_COST
  result.pq = initIndexedMinHeap(n)
  result.rhs[result.goalCell] = 0
  result.pq.pushOrUpdate(result.goalCell, result.calcKey(result.goalCell))
  result.expansions = 0
  result.replans = 0

proc updateVertex*(d: var DStarLite; grid: WorldGrid; u: int32) =
  if u != d.goalCell:
    let ux = d.cellX(u)
    let uy = d.cellY(u)
    var bestRhs = INF_COST
    for dir in 0 ..< 8:
      let vx = ux + DX[dir]
      let vy = uy + DY[dir]
      if not grid.inBounds(vx, vy):
        continue
      let c = edgeCost(grid.perceived, d.w, d.h, ux, uy, vx, vy)
      if c >= INF_COST:
        continue
      let v = vy * d.w + vx
      let cand = if d.g[v] >= INF_COST: INF_COST else: c + d.g[v]
      if cand < bestRhs:
        bestRhs = cand
    d.rhs[u] = bestRhs

  if d.pq.contains(u):
    d.pq.remove(u)
  if d.g[u] != d.rhs[u]:
    d.pq.pushOrUpdate(u, d.calcKey(u))

proc computeShortestPath*(d: var DStarLite; grid: WorldGrid) =
  while d.pq.len > 0:
    let kOld = d.pq.topKey()
    let kStart = d.calcKey(d.startCell)
    if not (kOld < kStart or d.rhs[d.startCell] != d.g[d.startCell]):
      break

    let u = d.pq.popMin()
    inc(d.expansions)
    let kNew = d.calcKey(u)

    if kOld < kNew:
      d.pq.pushOrUpdate(u, kNew)
    elif d.g[u] > d.rhs[u]:
      d.g[u] = d.rhs[u]
      let ux = d.cellX(u)
      let uy = d.cellY(u)
      for dir in 0 ..< 8:
        let vx = ux + DX[dir]
        let vy = uy + DY[dir]
        if grid.inBounds(vx, vy):
          d.updateVertex(grid, vy * d.w + vx)
    else:
      d.g[u] = INF_COST
      d.updateVertex(grid, u)
      let ux = d.cellX(u)
      let uy = d.cellY(u)
      for dir in 0 ..< 8:
        let vx = ux + DX[dir]
        let vy = uy + DY[dir]
        if grid.inBounds(vx, vy):
          d.updateVertex(grid, vy * d.w + vx)

proc bestNextCell*(d: DStarLite; grid: WorldGrid): int32 =
  let ux = d.cellX(d.startCell)
  let uy = d.cellY(d.startCell)
  var bestV: int32 = -1
  var bestCost = INF_COST
  for dir in 0 ..< 8:
    let vx = ux + DX[dir]
    let vy = uy + DY[dir]
    if not grid.inBounds(vx, vy):
      continue
    let c = edgeCost(grid.perceived, d.w, d.h, ux, uy, vx, vy)
    if c >= INF_COST:
      continue
    let v = vy * d.w + vx
    let tot = if d.g[v] >= INF_COST: INF_COST else: c + d.g[v]
    if tot < bestCost:
      bestCost = tot
      bestV = v
  result = bestV

proc scanAndReplan*(d: var DStarLite; grid: var WorldGrid; lastStart: var int32; radius: int32): bool =
  let sx = d.cellX(d.startCell)
  let sy = d.cellY(d.startCell)
  var changed = false
  var dirty: seq[int32]

  let y0 = max(0'i32, sy - radius)
  let y1 = min(d.h - 1, sy + radius)
  let x0 = max(0'i32, sx - radius)
  let x1 = min(d.w - 1, sx + radius)

  for y in y0 .. y1:
    for x in x0 .. x1:
      let id = y * d.w + x
      if grid.perceived[id] != grid.truth[id]:
        grid.perceived[id] = grid.truth[id]
        changed = true
        dirty.add(id)

  if changed:
    d.km += octileHeuristic(d.cellX(lastStart), d.cellY(lastStart), sx, sy)
    lastStart = d.startCell
    inc(d.replans)

    # Update all changed cells and their 8-neighbors (since diagonal corner-cutting depends on neighbors)
    for id in dirty:
      let cx = d.cellX(id)
      let cy = d.cellY(id)
      d.updateVertex(grid, id)
      for dir in 0 ..< 8:
        let nx = cx + DX[dir]
        let ny = cy + DY[dir]
        if grid.inBounds(nx, ny):
          d.updateVertex(grid, ny * d.w + nx)
    d.computeShortestPath(grid)

  result = changed
