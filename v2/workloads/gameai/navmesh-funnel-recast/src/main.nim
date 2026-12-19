import std/math
import navmesh
import astar
import funnel

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc quantF64(x, scale: float64): uint64 {.inline.} =
  let s = x * scale
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc nextU64(rng: var uint64): uint64 {.inline.} =
  rng += 0x9E3779B97F4A7C15'u64
  var z = rng
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc makeDungeonGrid(w, h: int, seed: uint64, withTerrainCosts: bool): seq[int8] =
  var rng = seed
  result = newSeq[int8](w * h)
  for y in 0 ..< h:
    for x in 0 ..< w:
      if x == 0 or y == 0 or x == w - 1 or y == h - 1:
        result[y * w + x] = -1'i8
      else:
        result[y * w + x] = 1'i8

  # Add deterministic interior walls/pillars with doorways so every sector stays reachable
  for row in countup(4, h - 5, 5):
    let doorA = 2 + int(nextU64(rng) mod uint64(w div 3))
    let doorB = (w div 2) + 1 + int(nextU64(rng) mod uint64(w div 3))
    for x in 1 ..< w - 1:
      if abs(x - doorA) > 1 and abs(x - doorB) > 1:
        result[row * w + x] = -1'i8

  for col in countup(6, w - 6, 7):
    let doorC = 2 + int(nextU64(rng) mod uint64(h div 3))
    let doorD = (h div 2) + 1 + int(nextU64(rng) mod uint64(h div 3))
    for y in 1 ..< h - 1:
      if abs(y - doorC) > 1 and abs(y - doorD) > 1:
        result[y * w + col] = -1'i8

  if withTerrainCosts:
    # Add fast road strip and slow mud/water patches
    for y in 1 ..< h - 1:
      for x in 1 ..< w - 1:
        if result[y * w + x] >= 0'i8:
          if x == 2 or y == h - 3:
            result[y * w + x] = 0'i8 # Road
          elif x > w div 4 and x < (3 * w) div 4 and y > h div 4 and y < (3 * h) div 4:
            if ((x + y) mod 5) == 0:
              result[y * w + x] = 2'i8 # Mud
            elif ((x * 3 + y) mod 11) == 0:
              result[y * w + x] = 3'i8 # Water

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # 1. Exact analytical U-bend NavMesh test:
  #    Polygons wrap around a central wall [2..6, 2..6] in [0..8, 0..8]
  #    Start = (1, 1), Goal = (7, 1) -> shortest string-pulled path passes (2,2)->(6,2)? Wait:
  #    Let wall be [2..6, 0..5] so path must go up over y=5: (1,1) -> (2,5) -> (6,5) -> (7,1)
  var ubend = NavMesh()
  discard ubend.addConvexPoly([Vec2(x: 0, y: 0), Vec2(x: 2, y: 0), Vec2(x: 2, y: 5), Vec2(x: 0, y: 5)])
  discard ubend.addConvexPoly([Vec2(x: 0, y: 5), Vec2(x: 2, y: 5), Vec2(x: 2, y: 8), Vec2(x: 0, y: 8)])
  discard ubend.addConvexPoly([Vec2(x: 2, y: 5), Vec2(x: 6, y: 5), Vec2(x: 6, y: 8), Vec2(x: 2, y: 8)])
  discard ubend.addConvexPoly([Vec2(x: 6, y: 5), Vec2(x: 8, y: 5), Vec2(x: 8, y: 8), Vec2(x: 6, y: 8)])
  discard ubend.addConvexPoly([Vec2(x: 6, y: 0), Vec2(x: 8, y: 0), Vec2(x: 8, y: 5), Vec2(x: 6, y: 5)])
  ubend.linkPortals()

  let s0 = Vec2(x: 1.0, y: 1.0)
  let g0 = Vec2(x: 7.0, y: 1.0)
  let cor0 = findPolyCorridor(ubend, s0, g0, ubend.findPoly(s0), ubend.findPoly(g0))
  let fun0 = funnelPull(s0, g0, cor0, 0.0)
  # Expected waypoints: (1,1) -> (2,5) -> (6,5) -> (7,1), length = 2*sqrt(1+16) + 4 = 2*sqrt(17) + 4
  let expectedUbendLen = 2.0 * sqrt(17.0) + 4.0
  if not cor0.found or not fun0.valid or abs(fun0.pathLength - expectedUbendLen) > 1e-6:
    return 0xDEAD0001'u64

  h = fnv1a64(h, uint64(fun0.waypoints.len))
  h = fnv1a64(h, quantF64(fun0.pathLength, 1e6))

  # 2. Multi-room merged Dungeon NavMesh (28x28) + 25 path queries (radius 0.0 & 0.25)
  let g1 = makeDungeonGrid(28, 28, 0x123456789ABCDEF0'u64, false)
  let nm1 = buildMergedGridNavMesh(28, 28, g1)
  h = fnv1a64(h, uint64(nm1.polys.len))
  h = fnv1a64(h, uint64(nm1.portalCount))

  var walkablePts1: seq[Vec2]
  for p in nm1.polys:
    if p.area >= 0.99:
      walkablePts1.add(p.centroid)

  var rng = 0x5555AAAA11119999'u64
  for q in 0 ..< 25:
    let a = walkablePts1[int(nextU64(rng) mod uint64(walkablePts1.len))]
    let b = walkablePts1[int(nextU64(rng) mod uint64(walkablePts1.len))]
    let sp = nm1.findPoly(a)
    let gp = nm1.findPoly(b)
    let cor = findPolyCorridor(nm1, a, b, sp, gp)
    if cor.found:
      let fTight = funnelPull(a, b, cor, 0.0)
      let fAgent = funnelPull(a, b, cor, 0.25)
      if not fTight.valid or not fAgent.valid:
        return 0xDEAD1000'u64 or uint64(q)
      if fTight.pathLength + 1e-5 < vDist(a, b):
        return 0xDEAD2000'u64 or uint64(q)
      h = fnv1a64(h, uint64(cor.expandedNodes))
      h = fnv1a64(h, uint64(fTight.waypoints.len))
      h = fnv1a64(h, quantF64(fTight.pathLength, 1e5))
      h = fnv1a64(h, quantF64(fAgent.pathLength, 1e5))

  # 3. Large Terrain-Cost Fortress Courtyard (44x44) + 30 weighted A* + Funnel queries
  let g2 = makeDungeonGrid(44, 44, 0xCAFEBABE00112233'u64, true)
  let nm2 = buildMergedGridNavMesh(44, 44, g2)
  h = fnv1a64(h, uint64(nm2.polys.len))
  h = fnv1a64(h, uint64(nm2.portalCount))

  var walkablePts2: seq[Vec2]
  for p in nm2.polys:
    if p.area >= 0.99:
      walkablePts2.add(p.centroid)

  for q in 0 ..< 30:
    let a = walkablePts2[int(nextU64(rng) mod uint64(walkablePts2.len))]
    let b = walkablePts2[int(nextU64(rng) mod uint64(walkablePts2.len))]
    let sp = nm2.findPoly(a)
    let gp = nm2.findPoly(b)
    let cor = findPolyCorridor(nm2, a, b, sp, gp)
    if cor.found:
      let f = funnelPull(a, b, cor, 0.18)
      if not f.valid:
        return 0xDEAD3000'u64 or uint64(q)
      h = fnv1a64(h, uint64(cor.polyPath.len))
      h = fnv1a64(h, uint64(f.waypoints.len))
      h = fnv1a64(h, quantF64(f.pathLength, 1e5))
      h = fnv1a64(h, quantF64(cor.astarCost, 1e4))

  h
