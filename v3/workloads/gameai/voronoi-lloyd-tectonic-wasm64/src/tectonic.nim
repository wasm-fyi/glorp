{.push checks: off.}

import geometry, voronoi

const
  NumPlates* = 10
  SeaLevel* = 0.28

type
  Plate* = object
    seedCell*: int32
    drift*: Vec2
    isOceanic*: bool
    baseElev*: float64

  WatershedCell* = object
    plateId*: int32
    elevation*: float64
    filledElev*: float64
    moisture*: float64
    rainfall*: float64
    downslope*: int32     # -1 means ocean/sink outlet
    discharge*: float64
    strahler*: int32
    isLand*: bool
    isCoast*: bool

  TectonicWorld* = object
    plates*: array[NumPlates, Plate]
    data*: array[NumSites, WatershedCell]
    topoOrder*: array[NumSites, int32]
    topoCount*: int32
    riverSegments*: int32
    maxStrahler*: int32
    totalDischarge*: float64
    landCells*: int32

type
  HeapItem = object
    cell: int32
    elev: float64

  MinHeap = object
    items: array[NumSites, HeapItem]
    size: int32

proc heapPush(h: var MinHeap; cell: int32; elev: float64) =
  var i = h.size
  h.items[i] = HeapItem(cell: cell, elev: elev)
  h.size += 1
  while i > 0:
    let p = (i - 1) shr 1
    if h.items[p].elev <= h.items[i].elev:
      break
    let tmp = h.items[p]
    h.items[p] = h.items[i]
    h.items[i] = tmp
    i = p

proc heapPop(h: var MinHeap): HeapItem =
  result = h.items[0]
  h.size -= 1
  if h.size > 0:
    h.items[0] = h.items[h.size]
    var i: int32 = 0
    while true:
      let l = (i shl 1) + 1
      let r = l + 1
      var smallest = i
      if l < h.size and h.items[l].elev < h.items[smallest].elev:
        smallest = l
      if r < h.size and h.items[r].elev < h.items[smallest].elev:
        smallest = r
      if smallest == i:
        break
      let tmp = h.items[i]
      h.items[i] = h.items[smallest]
      h.items[smallest] = tmp
      i = smallest

proc assignPlates(mesh: VoronoiMesh; world: var TectonicWorld; rng: var uint64) =
  for i in 0'i32 ..< NumSites:
    world.data[i].plateId = -1

  # Pick well-separated plate seeds
  var queue: array[NumSites, int32]
  var head: int32 = 0
  var tail: int32 = 0

  for p in 0'i32 ..< NumPlates:
    var bestCell: int32 = (p * 19 + int32(splitmix64(rng) mod 17'u64)) mod NumSites
    var bestScore = -1.0
    for attempt in 0 ..< 24:
      let cand = int32(splitmix64(rng) mod uint64(NumSites))
      if world.data[cand].plateId != -1: continue
      var minD = 1e18
      for prev in 0'i32 ..< p:
        let d = distSq(mesh.cells[cand].site, mesh.cells[world.plates[prev].seedCell].site)
        if d < minD: minD = d
      if p == 0 or minD > bestScore:
        bestScore = minD
        bestCell = cand

    let angle = rand01(rng) * 6.283185307179586
    # Deterministic sin/cos approximation via Taylor/range reduction or simple unit vector from random point
    let ux = (rand01(rng) * 2.0 - 1.0)
    let uy = (rand01(rng) * 2.0 - 1.0)
    let ul = sqrt64(ux * ux + uy * uy + 1e-9)
    let isOcean = (p < 4) or (mesh.cells[bestCell].isBorder and (p and 1) == 0)
    world.plates[p] = Plate(
      seedCell: bestCell,
      drift: Vec2(x: (ux / ul) * (0.6 + 0.6 * rand01(rng)), y: (uy / ul) * (0.6 + 0.6 * rand01(rng))),
      isOceanic: isOcean,
      baseElev: if isOcean: 0.12 + 0.08 * rand01(rng) else: 0.38 + 0.14 * rand01(rng)
    )
    discard angle
    world.data[bestCell].plateId = p
    queue[tail] = bestCell
    tail += 1

  # Multi-source randomized BFS over Voronoi dual graph
  while head < tail:
    let u = queue[head]
    head += 1
    let pid = world.data[u].plateId
    let c = mesh.cells[u]
    for k in 0'i32 ..< c.neighborCount:
      let v = c.neighbors[k]
      if world.data[v].plateId == -1:
        world.data[v].plateId = pid
        queue[tail] = v
        tail += 1

proc computeElevation(mesh: VoronoiMesh; world: var TectonicWorld; rng: var uint64) =
  var rawElev: array[NumSites, float64]
  var uplift: array[NumSites, float64]

  for i in 0'i32 ..< NumSites:
    let pid = world.data[i].plateId
    rawElev[i] = world.plates[pid].baseElev + (rand01(rng) - 0.5) * 0.06
    uplift[i] = 0.0

  # Convergent / divergent tectonic boundary stress
  for i in 0'i32 ..< NumSites:
    let ci = mesh.cells[i]
    let pi = world.data[i].plateId
    let di = world.plates[pi].drift
    for k in 0'i32 ..< ci.neighborCount:
      let j = ci.neighbors[k]
      let pj = world.data[j].plateId
      if pi == pj: continue
      let dj = world.plates[pj].drift
      let dx = mesh.cells[j].site.x - ci.site.x
      let dy = mesh.cells[j].site.y - ci.site.y
      let len = sqrt64(dx * dx + dy * dy + 1e-9)
      let nx = dx / len
      let ny = dy / len
      # Relative convergence along edge normal (di - dj) . n > 0 => plates collide
      let relConv = (di.x - dj.x) * nx + (di.y - dj.y) * ny
      if relConv > 0.0:
        let boost = relConv * (if not world.plates[pi].isOceanic or not world.plates[pj].isOceanic: 0.42 else: 0.22)
        uplift[i] += boost
      else:
        # Divergent rift trough
        uplift[i] += relConv * 0.14

  # Propagate tectonic ridge uplift inward via 3 relaxation passes
  var smoothed = uplift
  for pass in 0 ..< 3:
    var nextU: array[NumSites, float64]
    for i in 0'i32 ..< NumSites:
      let ci = mesh.cells[i]
      var sum = smoothed[i] * 2.0
      var w = 2.0
      for k in 0'i32 ..< ci.neighborCount:
        sum += smoothed[ci.neighbors[k]] * 0.75
        w += 0.75
      nextU[i] = sum / w
    smoothed = nextU

  # Coastal border falloff ensures open ocean perimeter so all rivers drain cleanly
  for i in 0'i32 ..< NumSites:
    let p = mesh.cells[i].site
    let bx = min64(p.x, DomainW - p.x) / (DomainW * 0.5)
    let by = min64(p.y, DomainH - p.y) / (DomainH * 0.5)
    let edgeFactor = clamp64(min64(bx, by) * 2.4, 0.0, 1.0)
    var e = (rawElev[i] + smoothed[i]) * (0.25 + 0.75 * edgeFactor)
    if mesh.cells[i].isBorder:
      e = min64(e, SeaLevel - 0.12)
    world.data[i].elevation = clamp64(e, 0.0, 1.5)
    world.data[i].isLand = world.data[i].elevation > SeaLevel
    world.data[i].isCoast = false

  for i in 0'i32 ..< NumSites:
    if not world.data[i].isLand: continue
    let ci = mesh.cells[i]
    for k in 0'i32 ..< ci.neighborCount:
      if not world.data[ci.neighbors[k]].isLand:
        world.data[i].isCoast = true
        break

proc buildWatershedTree*(mesh: VoronoiMesh; world: var TectonicWorld): bool =
  ## Priority-Flood depression filling (Barnes et al.) + steepest-descent downslope tree + Strahler order.
  var visited: array[NumSites, bool]
  var heap: MinHeap
  heap.size = 0

  for i in 0'i32 ..< NumSites:
    visited[i] = false
    world.data[i].downslope = -1
    world.data[i].discharge = 0.0
    world.data[i].strahler = 1
    if not world.data[i].isLand or mesh.cells[i].isBorder:
      visited[i] = true
      world.data[i].filledElev = world.data[i].elevation
      heapPush(heap, i, world.data[i].filledElev)

  world.topoCount = 0
  # Pop lowest-elevation cells outward from ocean; assign downslope parent to the neighbor that discovered it!
  while heap.size > 0:
    let cur = heapPop(heap)
    let u = cur.cell
    let ci = mesh.cells[u]
    for k in 0'i32 ..< ci.neighborCount:
      let v = ci.neighbors[k]
      if visited[v]: continue
      visited[v] = true
      # Enforce strictly increasing filled elevation away from ocean so downslope tree is acyclic
      let minValid = cur.elev + 1e-5
      world.data[v].filledElev = max64(world.data[v].elevation, minValid)
      world.data[v].downslope = u
      heapPush(heap, v, world.data[v].filledElev)

  # Refine downslope to steepest actual descent among neighbors with strictly lower filledElev
  for i in 0'i32 ..< NumSites:
    if not world.data[i].isLand:
      world.data[i].downslope = -1
      continue
    let ci = mesh.cells[i]
    let ei = world.data[i].filledElev
    var bestNb = world.data[i].downslope
    var bestSlope = -1.0
    for k in 0'i32 ..< ci.neighborCount:
      let v = ci.neighbors[k]
      let ev = world.data[v].filledElev
      if ev < ei - 1e-9:
        let d = dist(ci.site, mesh.cells[v].site)
        let slope = (ei - ev) / max64(d, 1.0)
        if slope > bestSlope:
          bestSlope = slope
          bestNb = v
    world.data[i].downslope = bestNb

  # Compute topological order (leaves to outlets) via in-degree Kahn's algorithm
  var indeg: array[NumSites, int32]
  for i in 0'i32 ..< NumSites:
    indeg[i] = 0
  for i in 0'i32 ..< NumSites:
    let p = world.data[i].downslope
    if p >= 0:
      indeg[p] += 1

  var q: array[NumSites, int32]
  var qh: int32 = 0
  var qt: int32 = 0
  for i in 0'i32 ..< NumSites:
    if indeg[i] == 0:
      q[qt] = i
      qt += 1

  world.topoCount = 0
  while qh < qt:
    let u = q[qh]
    qh += 1
    world.topoOrder[world.topoCount] = u
    world.topoCount += 1
    let p = world.data[u].downslope
    if p >= 0:
      indeg[p] -= 1
      if indeg[p] == 0:
        q[qt] = p
        qt += 1

  # Must have processed every cell (acyclic watershed guarantee)
  if world.topoCount != NumSites:
    return false

  # Moisture & rainfall from westerly wind + elevation orographic precipitation
  for i in 0'i32 ..< NumSites:
    let xNorm = mesh.cells[i].site.x / DomainW
    let rain = if world.data[i].isLand:
      (0.45 + 0.55 * (1.0 - xNorm) + 0.65 * max64(world.data[i].elevation - SeaLevel, 0.0)) * (mesh.cells[i].area / 5200.0)
    else:
      0.0
    world.data[i].moisture = 1.0 - 0.5 * xNorm
    world.data[i].rainfall = rain
    world.data[i].discharge = rain

  # Accumulate discharge & Strahler order in topological order (upstream -> downstream)
  var maxChildStrahler: array[NumSites, int32]
  var maxChildCount: array[NumSites, int32]
  for i in 0'i32 ..< NumSites:
    maxChildStrahler[i] = 0
    maxChildCount[i] = 0

  world.riverSegments = 0
  world.maxStrahler = 1
  world.totalDischarge = 0.0
  world.landCells = 0

  for idx in 0'i32 ..< world.topoCount:
    let u = world.topoOrder[idx]
    if world.data[u].isLand:
      world.landCells += 1
      if maxChildStrahler[u] > 0:
        world.data[u].strahler = if maxChildCount[u] >= 2: maxChildStrahler[u] + 1 else: maxChildStrahler[u]
      else:
        world.data[u].strahler = 1
      if world.data[u].strahler > world.maxStrahler:
        world.maxStrahler = world.data[u].strahler

    let p = world.data[u].downslope
    if p >= 0 and world.data[u].isLand:
      world.data[p].discharge += world.data[u].discharge
      world.riverSegments += 1
      let su = world.data[u].strahler
      if su > maxChildStrahler[p]:
        maxChildStrahler[p] = su
        maxChildCount[p] = 1
      elif su == maxChildStrahler[p]:
        maxChildCount[p] += 1
    elif world.data[u].isLand:
      world.totalDischarge += world.data[u].discharge

  # Total discharge exiting land into ocean cells
  var oceanOutletSum = 0.0
  var totalLandRain = 0.0
  for i in 0'i32 ..< NumSites:
    if world.data[i].isLand:
      totalLandRain += world.data[i].rainfall
      let p = world.data[i].downslope
      if p >= 0 and not world.data[p].isLand:
        oceanOutletSum += world.data[i].discharge
      elif p < 0:
        oceanOutletSum += world.data[i].discharge
  world.totalDischarge = oceanOutletSum
  # Verify water conservation within floating-point tolerance
  abs64(oceanOutletSum - totalLandRain) < 1e-4

proc generateTectonicWorld*(mesh: var VoronoiMesh; world: var TectonicWorld; seed: uint64): bool =
  var rng = seed
  initSites(mesh, rng)
  for it in 0 ..< 3:
    lloydRelaxStep(mesh)
  buildVoronoi(mesh, extractAdjacency = true)
  if abs64(mesh.totalArea - DomainW * DomainH) > 1.0:
    return false
  assignPlates(mesh, world, rng)
  computeElevation(mesh, world, rng)
  buildWatershedTree(mesh, world)
