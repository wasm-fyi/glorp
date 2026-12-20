{.push checks: off.}

import geometry, voronoi, tectonic

proc glorp_heap_reset() {.importc.}

var
  gMesh: VoronoiMesh
  gWorld: TectonicWorld

proc fnv1aMix(h, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = (acc xor ((v shr uint64(s * 8)) and 0xff'u64)) * 1099511628211'u64
  acc

proc quantizeF64(x, scale: float64): uint64 {.inline.} =
  uint64(int64(x * scale + 0.5))

proc verifyGeometry(): bool =
  ## Known-answer unit test: clipping [0,100]^2 by x + y <= 100 yields triangle area = 5000.
  var p: Polygon
  p.len = 4
  p.verts[0] = Vec2(x: 0.0, y: 0.0)
  p.verts[1] = Vec2(x: 100.0, y: 0.0)
  p.verts[2] = Vec2(x: 100.0, y: 100.0)
  p.verts[3] = Vec2(x: 0.0, y: 100.0)
  clipPolygonHalfPlane(p, 1.0, 1.0, 100.0)
  var area = 0.0
  var cent: Vec2
  polygonAreaAndCentroid(p, area, cent)
  abs64(area - 5000.0) < 1e-6 and abs64(cent.x - 100.0 / 3.0) < 1e-6

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  if not verifyGeometry():
    return 0xDEAD0001'u64

  var hash = 14695981039346656037'u64

  let seeds = [0x123456789ABCDEF0'u64, 0xCAFEBABEDEADBEEF'u64]
  for epoch in 0 ..< 2:
    if not generateTectonicWorld(gMesh, gWorld, seeds[epoch]):
      return 0xDEAD0002'u64 + uint64(epoch)

    hash = fnv1aMix(hash, uint64(gWorld.landCells))
    hash = fnv1aMix(hash, uint64(gWorld.riverSegments))
    hash = fnv1aMix(hash, uint64(gWorld.maxStrahler))
    hash = fnv1aMix(hash, quantizeF64(gMesh.totalArea, 100.0))
    hash = fnv1aMix(hash, quantizeF64(gWorld.totalDischarge, 1024.0))

    for i in 0'i32 ..< NumSites:
      let c = gMesh.cells[i]
      let w = gWorld.data[i]
      hash = fnv1aMix(hash, quantizeF64(c.centroid.x, 256.0))
      hash = fnv1aMix(hash, quantizeF64(c.centroid.y, 256.0))
      hash = fnv1aMix(hash, quantizeF64(c.area, 64.0))
      hash = fnv1aMix(hash, uint64(c.neighborCount))
      hash = fnv1aMix(hash, uint64(w.plateId))
      hash = fnv1aMix(hash, quantizeF64(w.filledElev, 4096.0))
      hash = fnv1aMix(hash, uint64(w.downslope + 1))
      hash = fnv1aMix(hash, uint64(w.strahler))
      hash = fnv1aMix(hash, quantizeF64(w.discharge, 1024.0))

  hash
