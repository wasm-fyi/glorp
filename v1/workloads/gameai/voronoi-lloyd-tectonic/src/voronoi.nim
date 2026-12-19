{.push checks: off.}

import geometry

const
  DomainW* = 1000.0
  DomainH* = 1000.0
  NumSites* = 192
  MaxNeighbors* = 16

type
  Cell* = object
    site*: Vec2
    centroid*: Vec2
    poly*: Polygon
    area*: float64
    neighbors*: array[MaxNeighbors, int32]
    neighborCount*: int32
    isBorder*: bool

  VoronoiMesh* = object
    cells*: array[NumSites, Cell]
    siteOrder*: array[NumSites, int32]
    totalArea*: float64

proc initSites*(mesh: var VoronoiMesh; rng: var uint64) =
  ## Stratified jittered initialization inside [0, DomainW] x [0, DomainH].
  ## 192 = 16 x 12 grid for balanced initial cells.
  let cols = 16
  let rows = 12
  let cw = DomainW / float64(cols)
  let ch = DomainH / float64(rows)
  var idx: int32 = 0
  for r in 0 ..< rows:
    for c in 0 ..< cols:
      let jx = 0.15 + 0.70 * rand01(rng)
      let jy = 0.15 + 0.70 * rand01(rng)
      mesh.cells[idx].site = Vec2(
        x: (float64(c) + jx) * cw,
        y: (float64(r) + jy) * ch
      )
      mesh.cells[idx].centroid = mesh.cells[idx].site
      mesh.cells[idx].neighborCount = 0
      mesh.cells[idx].isBorder = false
      idx += 1

proc sortOtherSitesByDist(mesh: VoronoiMesh; i: int32; order: var array[NumSites, int32]; dists: var array[NumSites, float64]): int32 =
  let si = mesh.cells[i].site
  var count: int32 = 0
  for j in 0'i32 ..< NumSites:
    if j == i: continue
    order[count] = j
    dists[count] = distSq(si, mesh.cells[j].site)
    count += 1

  # Insertion sort the nearest candidates into place; fast for N=192 and enables early bounding-circle exit
  for a in 1'i32 ..< count:
    let keyIdx = order[a]
    let keyD = dists[a]
    var b = a - 1
    while b >= 0 and dists[b] > keyD:
      order[b + 1] = order[b]
      dists[b + 1] = dists[b]
      b -= 1
    order[b + 1] = keyIdx
    dists[b + 1] = keyD
  count

proc addNeighborUnique(c: var Cell; nb: int32) {.inline.} =
  for k in 0'i32 ..< c.neighborCount:
    if c.neighbors[k] == nb:
      return
  if c.neighborCount < MaxNeighbors:
    c.neighbors[c.neighborCount] = nb
    c.neighborCount += 1

proc buildVoronoi*(mesh: var VoronoiMesh; extractAdjacency: bool) =
  var order: array[NumSites, int32]
  var dists: array[NumSites, float64]
  mesh.totalArea = 0.0

  for i in 0'i32 ..< NumSites:
    let si = mesh.cells[i].site
    var poly: Polygon
    poly.len = 4
    poly.verts[0] = Vec2(x: 0.0, y: 0.0)
    poly.verts[1] = Vec2(x: DomainW, y: 0.0)
    poly.verts[2] = Vec2(x: DomainW, y: DomainH)
    poly.verts[3] = Vec2(x: 0.0, y: DomainH)

    let count = sortOtherSitesByDist(mesh, i, order, dists)
    var maxVertDistSq = DomainW * DomainW + DomainH * DomainH

    for k in 0'i32 ..< count:
      # Half-plane between si and sj cannot clip poly if distance(si, sj) > 2 * maxR
      if dists[k] > 4.0 * maxVertDistSq + 1.0:
        break
      let j = order[k]
      let sj = mesh.cells[j].site
      let nx = sj.x - si.x
      let ny = sj.y - si.y
      let c = 0.5 * (sj.x * sj.x + sj.y * sj.y - si.x * si.x - si.y * si.y)
      clipPolygonHalfPlane(poly, nx, ny, c)

      maxVertDistSq = 0.0
      for v in 0'i32 ..< poly.len:
        let d2 = distSq(si, poly.verts[v])
        if d2 > maxVertDistSq:
          maxVertDistSq = d2

    mesh.cells[i].poly = poly
    var area = 0.0
    var cent = si
    polygonAreaAndCentroid(poly, area, cent)
    mesh.cells[i].area = area
    mesh.cells[i].centroid = cent
    mesh.cells[i].neighborCount = 0
    mesh.cells[i].isBorder = false
    mesh.totalArea += area

    for v in 0'i32 ..< poly.len:
      let p = poly.verts[v]
      if p.x <= 1e-4 or p.x >= DomainW - 1e-4 or p.y <= 1e-4 or p.y >= DomainH - 1e-4:
        mesh.cells[i].isBorder = true
        break

  if not extractAdjacency:
    return

  # Two Voronoi cells are adjacent iff they share a clipped polygon edge (2 shared vertices within eps)
  for i in 0'i32 ..< NumSites:
    let pi = mesh.cells[i].poly
    for j in (i + 1'i32) ..< NumSites:
      # Quick bounding-distance reject
      if distSq(mesh.cells[i].site, mesh.cells[j].site) > 120000.0:
        continue
      let pj = mesh.cells[j].poly
      var shared = 0
      for a in 0'i32 ..< pi.len:
        let va = pi.verts[a]
        for b in 0'i32 ..< pj.len:
          if distSq(va, pj.verts[b]) < 1e-3:
            shared += 1
            break
        if shared >= 2:
          break
      if shared >= 2:
        addNeighborUnique(mesh.cells[i], j)
        addNeighborUnique(mesh.cells[j], i)

proc lloydRelaxStep*(mesh: var VoronoiMesh) =
  buildVoronoi(mesh, extractAdjacency = false)
  for i in 0'i32 ..< NumSites:
    let c = mesh.cells[i].centroid
    mesh.cells[i].site = Vec2(
      x: clamp64(c.x, 1.0, DomainW - 1.0),
      y: clamp64(c.y, 1.0, DomainH - 1.0)
    )
