{.push checks: off.}

import s2cell
import coverer

const
  NUM_PTS = 512

type
  IndexedEntry = object
    cellId: S2CellId
    pt: S2Point
    origIdx: int32

var
  gEntries: array[NUM_PTS, IndexedEntry]
  gCoordBuf: array[NUM_PTS, int32]

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc randF64(state: var uint64): float64 {.inline.} =
  float64(splitmix64(state) and 0xFFFFFF'u64) / 16777216.0

# 4-lane vectorizable SIMD128 digest over quantized Hilbert CellID signatures
proc simdCellDigest(buf: ptr array[NUM_PTS, int32], n: int32): uint64 =
  var lane0, lane1, lane2, lane3: uint32 = 0x243f6a88'u32
  var i = 0'i32
  while i + 3 < n:
    lane0 = (lane0 + uint32(buf[i])) xor 0x9e3779b9'u32
    lane1 = (lane1 + uint32(buf[i + 1])) xor 0x7f4a7c15'u32
    lane2 = (lane2 + uint32(buf[i + 2])) xor 0xbf58476d'u32
    lane3 = (lane3 + uint32(buf[i + 3])) xor 0x94d049bb'u32
    i += 4
  (uint64(lane0 xor lane2) shl 32) or uint64(lane1 xor lane3)

proc sortEntries() =
  for i in 1 ..< NUM_PTS:
    let key = gEntries[i]
    var j = i
    while j > 0 and gEntries[j - 1].cellId > key.cellId:
      gEntries[j] = gEntries[j - 1]
      j -= 1
    gEntries[j] = key

proc lowerBound(target: S2CellId): int32 =
  var lo = 0'i32
  var hi = NUM_PTS.int32
  while lo < hi:
    let mid = lo + ((hi - lo) shr 1)
    if gEntries[mid].cellId < target:
      lo = mid + 1
    else:
      hi = mid
  lo

proc unionContainsCell(cu: CellUnion, target: S2CellId): bool =
  var lo = 0'i32
  var hi = cu.len - 1
  while lo <= hi:
    let mid = lo + ((hi - lo) shr 1)
    let c = cu.cells[mid]
    if target < c.rangeMin():
      hi = mid - 1
    elif target > c.rangeMax():
      lo = mid + 1
    else:
      return true
  false

proc benchmark*(): uint64 {.exportc.} =
  var rng = 0x9e3779b97f4a7c15'u64
  var digest = 14695981039346656037'u64

  # 1. Generate 512 spherical points across all 6 cube faces & poles, compute S2 Hilbert CellIDs
  for i in 0'i32 ..< NUM_PTS.int32:
    let lat = -88.0 + 176.0 * randF64(rng)
    let lon = -180.0 + 360.0 * randF64(rng)
    let p = fromLatLonDeg(lat, lon)
    let cid = fromPoint(p)

    # Verify round-trip Face/IJ -> Point stays within ~1 meter (micro-radian precision)
    let pBack = cid.toPoint()
    if chordDist2(p, pBack) > 1e-10:
      return 0xDEAD0001'u64 or uint64(i)

    gEntries[i] = IndexedEntry(cellId: cid, pt: p, origIdx: i)
    gCoordBuf[i] = int32(uint64(cid) shr 32)

  digest = fnv1a64(digest, simdCellDigest(addr gCoordBuf, NUM_PTS.int32))
  sortEntries()

  # Verify Hilbert CellIDs are strictly monotonic and valid level-30 cells
  for i in 0'i32 ..< NUM_PTS.int32:
    if gEntries[i].cellId.level() != 30:
      return 0xDEAD0002'u64 or uint64(i)
    if i > 0 and gEntries[i].cellId < gEntries[i - 1].cellId:
      return 0xDEAD0003'u64 or uint64(i)

  # 2. Run 16 S2Cap region-coverer queries spanning face edges, antimeridian, and poles
  for q in 0'i32 ..< 16'i32:
    let lat = -75.0 + 150.0 * randF64(rng)
    let lon = -180.0 + 360.0 * randF64(rng)
    let radiusDeg = 6.0 + 14.0 * randF64(rng)
    let cap = capFromAngleDeg(fromLatLonDeg(lat, lon), radiusDeg)
    let cu = coverCap(cap, 2, 10, 18)

    if cu.len == 0 or cu.len > 24:
      return 0xDEAD0010'u64 or uint64(q)

    # Every cell in the cover must be disjoint/sorted
    for k in 1 ..< cu.len:
      if cu.cells[k] <= cu.cells[k - 1] or cu.cells[k - 1].intersects(cu.cells[k]):
        return 0xDEAD0011'u64 or uint64(q)

    # Query sorted S2 CellID index via CellUnion interval scans
    var idxHits = 0'i32
    var idxXor = 0'u64
    for k in 0 ..< cu.len:
      let rMin = cu.cells[k].rangeMin()
      let rMax = cu.cells[k].rangeMax()
      var pos = lowerBound(rMin)
      while pos < NUM_PTS.int32 and gEntries[pos].cellId <= rMax:
        if capContains(cap, gEntries[pos].pt):
          idxHits += 1
          idxXor = idxXor xor uint64(gEntries[pos].origIdx + 1)
        pos += 1

    # Brute-force reference check: cover MUST have 100% recall!
    var refHits = 0'i32
    var refXor = 0'u64
    for i in 0'i32 ..< NUM_PTS.int32:
      if capContains(cap, gEntries[i].pt):
        if not unionContainsCell(cu, gEntries[i].cellId):
          return 0xDEAD0012'u64 or uint64(q)
        refHits += 1
        refXor = refXor xor uint64(gEntries[i].origIdx + 1)

    if idxHits != refHits or idxXor != refXor:
      return 0xDEAD0013'u64 or uint64(q)

    digest = fnv1a64(digest, uint64(cu.len))
    digest = fnv1a64(digest, uint64(idxHits))
    digest = fnv1a64(digest, idxXor)

  # 3. Spherical convex polygon region covering (crosses cube-face boundaries)
  for q in 0'i32 ..< 8'i32:
    let baseLat = -40.0 + float64(q) * 11.0
    let baseLon = -150.0 + float64(q) * 42.0
    var poly: S2Poly
    poly.nVerts = 4
    poly.verts[0] = fromLatLonDeg(baseLat - 12.0, baseLon - 15.0)
    poly.verts[1] = fromLatLonDeg(baseLat - 10.0, baseLon + 16.0)
    poly.verts[2] = fromLatLonDeg(baseLat + 14.0, baseLon + 14.0)
    poly.verts[3] = fromLatLonDeg(baseLat + 12.0, baseLon - 14.0)

    let cu = coverPoly(poly, 2, 10, 18)
    if cu.len == 0:
      return 0xDEAD0020'u64 or uint64(q)

    var idxHits = 0'i32
    for k in 0 ..< cu.len:
      let rMin = cu.cells[k].rangeMin()
      let rMax = cu.cells[k].rangeMax()
      var pos = lowerBound(rMin)
      while pos < NUM_PTS.int32 and gEntries[pos].cellId <= rMax:
        if polyContains(poly, gEntries[pos].pt):
          idxHits += 1
        pos += 1

    var refHits = 0'i32
    for i in 0'i32 ..< NUM_PTS.int32:
      if polyContains(poly, gEntries[i].pt):
        if not unionContainsCell(cu, gEntries[i].cellId):
          return 0xDEAD0021'u64 or uint64(q)
        refHits += 1

    if idxHits != refHits:
      return 0xDEAD0022'u64 or uint64(q)

    digest = fnv1a64(digest, uint64(cu.len))
    digest = fnv1a64(digest, uint64(idxHits))

  digest
