import std/math

type
  Vec2* = object
    x*, y*: float64

  TerrainKind* = enum
    tkRoad = 0
    tkNormal = 1
    tkMud = 2
    tkWater = 3

  NavPoly* = object
    verts*: seq[int32]       # CCW vertex indices into NavMesh.verts
    neighbors*: seq[int32]   # neighbor poly index per edge (-1 = solid wall)
    centroid*: Vec2
    area*: float64
    cost*: float64
    terrain*: TerrainKind

  NavMesh* = object
    verts*: seq[Vec2]
    polys*: seq[NavPoly]
    portalCount*: int

proc simd_poly_area_and_centroid(verts: ptr Vec2, nv: cint, outC: ptr Vec2): float64 {.importc.}
proc simd_point_in_convex_poly(verts: ptr Vec2, nv: cint, px, py: float64): cint {.importc.}
proc simd_polyline_length*(pts: ptr Vec2, n: cint): float64 {.importc.}

proc triArea2*(a, b, c: Vec2): float64 {.inline.} =
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)

proc vDist*(a, b: Vec2): float64 {.inline.} =
  let dx = b.x - a.x
  let dy = b.y - a.y
  sqrt(dx * dx + dy * dy)

proc vEqual*(a, b: Vec2, eps = 1e-8): bool {.inline.} =
  let dx = a.x - b.x
  let dy = a.y - b.y
  (dx * dx + dy * dy) <= eps * eps

proc terrainCost*(t: TerrainKind): float64 {.inline.} =
  case t
  of tkRoad: 0.75
  of tkNormal: 1.0
  of tkMud: 2.4
  of tkWater: 4.5

proc addVertex*(mesh: var NavMesh, x, y: float64): int32 =
  for i, v in mesh.verts:
    if abs(v.x - x) < 1e-9 and abs(v.y - y) < 1e-9:
      return int32(i)
  mesh.verts.add(Vec2(x: x, y: y))
  int32(mesh.verts.len - 1)

proc addConvexPoly*(mesh: var NavMesh, pts: openArray[Vec2], terrain: TerrainKind = tkNormal): int32 =
  var vIdxs = newSeq[int32](pts.len)
  var localVerts = newSeq[Vec2](pts.len)
  for i, p in pts:
    vIdxs[i] = mesh.addVertex(p.x, p.y)
    localVerts[i] = p

  var c: Vec2
  var area = simd_poly_area_and_centroid(addr localVerts[0], cint(pts.len), addr c)
  if area < 0.0:
    # Ensure CCW winding
    var rev = newSeq[int32](pts.len)
    var revPts = newSeq[Vec2](pts.len)
    for i in 0 ..< pts.len:
      rev[i] = vIdxs[pts.len - 1 - i]
      revPts[i] = localVerts[pts.len - 1 - i]
    vIdxs = rev
    area = simd_poly_area_and_centroid(addr revPts[0], cint(pts.len), addr c)

  var nbs = newSeq[int32](pts.len)
  for i in 0 ..< pts.len:
    nbs[i] = -1'i32

  mesh.polys.add(NavPoly(
    verts: vIdxs,
    neighbors: nbs,
    centroid: c,
    area: area,
    cost: terrainCost(terrain),
    terrain: terrain
  ))
  int32(mesh.polys.len - 1)

proc linkPortals*(mesh: var NavMesh) =
  # Reset neighbors and match opposite directed edges (a->b vs b->a)
  for i in 0 ..< mesh.polys.len:
    for e in 0 ..< mesh.polys[i].neighbors.len:
      mesh.polys[i].neighbors[e] = -1'i32

  var portals = 0
  for i in 0 ..< mesh.polys.len:
    let ni = mesh.polys[i].verts.len
    for ei in 0 ..< ni:
      if mesh.polys[i].neighbors[ei] >= 0: continue
      let ai = mesh.polys[i].verts[ei]
      let bi = mesh.polys[i].verts[(ei + 1) mod ni]
      for j in (i + 1) ..< mesh.polys.len:
        let nj = mesh.polys[j].verts.len
        var matched = false
        for ej in 0 ..< nj:
          let aj = mesh.polys[j].verts[ej]
          let bj = mesh.polys[j].verts[(ej + 1) mod nj]
          if ai == bj and bi == aj:
            mesh.polys[i].neighbors[ei] = int32(j)
            mesh.polys[j].neighbors[ej] = int32(i)
            portals += 1
            matched = true
            break
        if matched: break
  mesh.portalCount = portals

# Merge walkable grid cells with identical terrain into maximal convex rectangles,
# inserting shared vertices along neighboring T-junctions so edges match 1-to-1!
proc buildMergedGridNavMesh*(w, h: int, grid: seq[int8]): NavMesh =
  # grid[y*w + x]: -1 = blocked wall, 0=Road, 1=Normal, 2=Mud, 3=Water
  var used = newSeq[bool](w * h)
  var rects: seq[tuple[x0, y0, x1, y1: int, tk: TerrainKind]]

  for y in 0 ..< h:
    for x in 0 ..< w:
      let idx = y * w + x
      if used[idx] or grid[idx] < 0'i8:
        continue
      let t = grid[idx]
      var rw = 1
      while x + rw < w and not used[y * w + (x + rw)] and grid[y * w + (x + rw)] == t:
        rw += 1
      var rh = 1
      var canGrow = true
      while y + rh < h and canGrow:
        for dx in 0 ..< rw:
          let cIdx = (y + rh) * w + (x + dx)
          if used[cIdx] or grid[cIdx] != t:
            canGrow = false
            break
        if canGrow:
          rh += 1
      for dy in 0 ..< rh:
        for dx in 0 ..< rw:
          used[(y + dy) * w + (x + dx)] = true
      rects.add((x, y, x + rw, y + rh, TerrainKind(t)))

  # Subdivide rectangle boundary edges at any adjacent corner T-junctions so portals match exactly
  var xSplits = newSeq[bool](w + 1)
  var ySplits = newSeq[bool](h + 1)
  for r in rects:
    xSplits[r.x0] = true; xSplits[r.x1] = true
    ySplits[r.y0] = true; ySplits[r.y1] = true

  for r in rects:
    var polyPts = newSeqOfCap[Vec2](16)
    # Bottom edge: x0 -> x1 at y0
    for xx in r.x0 ..< r.x1:
      if xx == r.x0 or xSplits[xx]:
        polyPts.add(Vec2(x: float64(xx), y: float64(r.y0)))
    # Right edge: y0 -> y1 at x1
    for yy in r.y0 ..< r.y1:
      if yy == r.y0 or ySplits[yy]:
        polyPts.add(Vec2(x: float64(r.x1), y: float64(yy)))
    # Top edge: x1 -> x0 at y1
    for xx in countdown(r.x1, r.x0 + 1):
      if xx == r.x1 or xSplits[xx]:
        polyPts.add(Vec2(x: float64(xx), y: float64(r.y1)))
    # Left edge: y1 -> y0 at x0
    for yy in countdown(r.y1, r.y0 + 1):
      if yy == r.y1 or ySplits[yy]:
        polyPts.add(Vec2(x: float64(r.x0), y: float64(yy)))
    discard result.addConvexPoly(polyPts, r.tk)

  result.linkPortals()

proc pointInPoly*(mesh: NavMesh, polyIdx: int, p: Vec2): bool =
  let nv = mesh.polys[polyIdx].verts.len
  var pts = newSeq[Vec2](nv)
  for i in 0 ..< nv:
    pts[i] = mesh.verts[mesh.polys[polyIdx].verts[i]]
  simd_point_in_convex_poly(addr pts[0], cint(nv), p.x, p.y) != 0

proc findPoly*(mesh: NavMesh, p: Vec2): int32 =
  for i in 0 ..< mesh.polys.len:
    if pointInPoly(mesh, i, p):
      return int32(i)
  -1'i32
