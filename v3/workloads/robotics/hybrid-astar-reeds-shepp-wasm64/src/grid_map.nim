{.push checks: off.}

const
  GRID_W* = 72     # 36.0 m at 0.5 m resolution
  GRID_H* = 56     # 28.0 m at 0.5 m resolution
  CELL_RES* = 0.5'f32
  INV_RES* = 2.0'f32
  THETA_BINS* = 24
  VEH_RAD* = 0.92'f32
  FRONT_OFF* = 1.15'f32
  REAR_OFF* = -0.85'f32

type
  ParkingLot* = object
    occ*: array[GRID_W * GRID_H, uint8]
    dist*: array[GRID_W * GRID_H, float32]
    holonomicH*: array[GRID_W * GRID_H, float32]

proc fillRect(lot: var ParkingLot, x0, y0, x1, y1: int) =
  for y in max(0, y0) .. min(GRID_H - 1, y1):
    for x in max(0, x0) .. min(GRID_W - 1, x1):
      lot.occ[y * GRID_W + x] = 1

proc buildParkingLot*(lot: var ParkingLot) =
  for i in 0 ..< GRID_W * GRID_H:
    lot.occ[i] = 0
    lot.dist[i] = 20.0'f32

  # Outer parking lot walls
  for x in 0 ..< GRID_W:
    lot.occ[x] = 1
    lot.occ[(GRID_H - 1) * GRID_W + x] = 1
  for y in 0 ..< GRID_H:
    lot.occ[y * GRID_W] = 1
    lot.occ[y * GRID_W + (GRID_W - 1)] = 1

  # Row of parked cars along bottom (leaving perpendicular bay open around x=44..50)
  lot.fillRect(6, 2, 14, 10)
  lot.fillRect(18, 2, 26, 10)
  lot.fillRect(30, 2, 41, 10)
  # Open bay at x=42..50, y=2..11
  lot.fillRect(52, 2, 62, 10)

  # Central parking island + structural columns
  lot.fillRect(16, 24, 34, 30)
  lot.fillRect(42, 24, 56, 30)

  # Top row parked vehicles (leaving parallel bay around x=26..38, y=46..54)
  lot.fillRect(6, 45, 22, 53)
  lot.fillRect(42, 45, 62, 53)

  # Structural pillars in driving aisle
  lot.fillRect(10, 36, 12, 38)
  lot.fillRect(60, 16, 62, 18)

  # 2-pass Chamfer Euclidean distance transform
  let diag = CELL_RES * 1.4142135'f32
  for y in 0 ..< GRID_H:
    for x in 0 ..< GRID_W:
      let idx = y * GRID_W + x
      if lot.occ[idx] != 0:
        lot.dist[idx] = 0.0'f32
      else:
        var d = 20.0'f32
        if x > 0: d = min(d, lot.dist[idx - 1] + CELL_RES)
        if y > 0: d = min(d, lot.dist[idx - GRID_W] + CELL_RES)
        if x > 0 and y > 0: d = min(d, lot.dist[idx - GRID_W - 1] + diag)
        if x + 1 < GRID_W and y > 0: d = min(d, lot.dist[idx - GRID_W + 1] + diag)
        lot.dist[idx] = d

  for y in countdown(GRID_H - 1, 0):
    for x in countdown(GRID_W - 1, 0):
      let idx = y * GRID_W + x
      var d = lot.dist[idx]
      if x + 1 < GRID_W: d = min(d, lot.dist[idx + 1] + CELL_RES)
      if y + 1 < GRID_H: d = min(d, lot.dist[idx + GRID_W] + CELL_RES)
      if x + 1 < GRID_W and y + 1 < GRID_H: d = min(d, lot.dist[idx + GRID_W + 1] + diag)
      if x > 0 and y + 1 < GRID_H: d = min(d, lot.dist[idx + GRID_W - 1] + diag)
      lot.dist[idx] = d

# 2D Dijkstra holonomic-with-obstacles heuristic from goal cell
type
  DijNode = object
    idx: int32
    cost: float32

var gDijHeap: array[GRID_W * GRID_H * 2, DijNode]

proc computeHolonomicHeuristic*(lot: var ParkingLot, gx, gy: float32) =
  for i in 0 ..< GRID_W * GRID_H:
    lot.holonomicH[i] = 1e6'f32

  let sx = clamp(int(gx * INV_RES), 0, GRID_W - 1)
  let sy = clamp(int(gy * INV_RES), 0, GRID_H - 1)
  let startIdx = int32(sy * GRID_W + sx)
  lot.holonomicH[startIdx] = 0.0'f32

  var heapLen = 0
  template pushNode(n: DijNode) =
    var cur = heapLen
    gDijHeap[cur] = n
    heapLen += 1
    while cur > 0:
      let par = (cur - 1) shr 1
      if gDijHeap[par].cost <= gDijHeap[cur].cost: break
      let tmp = gDijHeap[par]
      gDijHeap[par] = gDijHeap[cur]
      gDijHeap[cur] = tmp
      cur = par

  pushNode(DijNode(idx: startIdx, cost: 0.0'f32))

  const dx8 = [-1, 1, 0, 0, -1, 1, -1, 1]
  const dy8 = [0, 0, -1, 1, -1, -1, 1, 1]
  const dc8 = [CELL_RES, CELL_RES, CELL_RES, CELL_RES,
               CELL_RES * 1.4142135'f32, CELL_RES * 1.4142135'f32,
               CELL_RES * 1.4142135'f32, CELL_RES * 1.4142135'f32]

  while heapLen > 0:
    let top = gDijHeap[0]
    heapLen -= 1
    if heapLen > 0:
      gDijHeap[0] = gDijHeap[heapLen]
      var cur = 0
      while true:
        let l = (cur shl 1) + 1
        let r = l + 1
        var best = cur
        if l < heapLen and gDijHeap[l].cost < gDijHeap[best].cost: best = l
        if r < heapLen and gDijHeap[r].cost < gDijHeap[best].cost: best = r
        if best == cur: break
        let tmp = gDijHeap[cur]
        gDijHeap[cur] = gDijHeap[best]
        gDijHeap[best] = tmp
        cur = best

    if top.cost > lot.holonomicH[top.idx]:
      continue
    let cx = top.idx mod GRID_W
    let cy = top.idx div GRID_W

    for d in 0 ..< 8:
      let nx = cx + dx8[d]
      let ny = cy + dy8[d]
      if nx < 0 or nx >= GRID_W or ny < 0 or ny >= GRID_H: continue
      let nidx = int32(ny * GRID_W + nx)
      if lot.dist[nidx] < VEH_RAD * 0.7'f32: continue
      let nc = top.cost + dc8[d]
      if nc < lot.holonomicH[nidx]:
        lot.holonomicH[nidx] = nc
        pushNode(DijNode(idx: nidx, cost: nc))
