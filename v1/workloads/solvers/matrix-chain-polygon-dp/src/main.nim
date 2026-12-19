{.push checks: off.}

import interval_dp

proc glorp_heap_reset() {.importc.}

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc cosApprox(a: float64): float64 {.inline.} =
  const PI = 3.14159265358979323846
  const TWO_PI = 6.28318530717958647692
  const HALF_PI = 1.57079632679489661923
  var x = a
  while x > PI: x -= TWO_PI
  while x < -PI: x += TWO_PI
  var sign = 1.0
  if x > HALF_PI:
    x = PI - x
    sign = -1.0
  elif x < -HALF_PI:
    x = -PI - x
    sign = -1.0
  let x2 = x * x
  sign * (1.0 - x2 * (0.5 - x2 * (1.0 / 24.0 - x2 * (1.0 / 720.0 - x2 * (1.0 / 40320.0 - x2 * (1.0 / 3628800.0 - x2 / 479001600.0))))))

proc sinApprox(a: float64): float64 {.inline.} =
  const HALF_PI = 1.57079632679489661923
  cosApprox(a - HALF_PI)

proc absF64(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc verifyKATs(h: var uint64): bool =
  # 1. CLRS Table 15.2 Matrix Chain [30, 35, 15, 5, 10, 20, 25] -> exact optimal = 15125
  let clrs = @[30'u64, 35, 15, 5, 10, 20, 25]
  let mres = solveMatrixChain(clrs)
  if mres.minOps != 15125'u64 or mres.verifiedOps != 15125'u64:
    return false
  h = fnv64(h, mres.minOps)
  h = fnv64(h, mres.treeHash)

  # 2. Regular hexagon (side = 10): perimeter 60 + 3 chords (each 10*sqrt(3)) -> exact triangle sum
  var hex = newSeq[Point2D](6)
  for i in 0 ..< 6:
    let ang = float64(i) * (6.28318530717958647692 / 6.0)
    hex[i] = Point2D(x: 10.0 * cosApprox(ang), y: 10.0 * sinApprox(ang))
  let pres = solvePolygonTriangulation(hex)
  let expectedHex = 60.0 + 2.0 * (3.0 * 10.0 * sqrtNr(3.0))
  if pres.triangleCount != 4 or absF64(pres.minWeight - expectedHex) > 1e-6 or
     absF64(pres.minWeight - pres.verifiedWeight) > 1e-6:
    return false
  h = fnv64(h, uint64(int64(pres.minWeight * 1e6)))

  # 3. Yao O(n^2) Quadrangle-Inequality DP must match naive O(n^3) DP exactly
  var w = newSeq[int64](28)
  var rng = 0x123456789abcdef0'u64
  for i in 0 ..< 28:
    w[i] = int64(10 + (splitmix64(rng) mod 200))
  let yao = solveQuadrangleYaoDP(w, true)
  let full = solveQuadrangleYaoDP(w, false)
  if yao.cost != full.cost:
    return false
  h = fnv64(h, uint64(yao.cost))
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64
  if not verifyKATs(h):
    return 0xDEAD0001'u64

  var rng = 0x9e3779b97f4a7c15'u64

  # 1. Matrix-chain multiplication DP across sizes n = 16..48
  for round in 0 ..< 12:
    let n = 16 + (round mod 9) * 4
    var dims = newSeq[uint64](n + 1)
    for i in 0 .. n:
      dims[i] = 8'u64 + (splitmix64(rng) mod 95'u64)
    let res = solveMatrixChain(dims)
    if res.minOps != res.verifiedOps or res.minOps == 0'u64:
      return 0xDEAD0002'u64
    h = fnv64(h, res.minOps)
    h = fnv64(h, res.treeHash)

  # 2. Convex polygon minimum triangulation across n = 12..36
  for round in 0 ..< 12:
    let n = 12 + (round mod 7) * 4
    var pts = newSeq[Point2D](n)
    let rx = 80.0 + float64(splitmix64(rng) mod 60)
    let ry = 60.0 + float64(splitmix64(rng) mod 70)
    var angle = 0.0
    var rawSteps = newSeq[float64](n)
    var stepSum = 0.0
    for i in 0 ..< n:
      rawSteps[i] = 0.4 + float64(splitmix64(rng) mod 100) / 100.0
      stepSum += rawSteps[i]
    for i in 0 ..< n:
      pts[i] = Point2D(x: rx * cosApprox(angle), y: ry * sinApprox(angle))
      angle += (rawSteps[i] / stepSum) * 6.28318530717958647692
    let res = solvePolygonTriangulation(pts)
    if res.triangleCount != int32(n - 2) or absF64(res.minWeight - res.verifiedWeight) > 1e-5:
      return 0xDEAD0003'u64
    h = fnv64(h, uint64(int64(res.minWeight * 1e4)))
    h = fnv64(h, res.diagHash)

  # 3. Yao O(n^2) quadrangle-inequality interval DP up to n = 96
  for round in 0 ..< 8:
    let n = 32 + round * 8
    var w = newSeq[int64](n)
    for i in 0 ..< n:
      w[i] = int64(5 + (splitmix64(rng) mod 500))
    let yao = solveQuadrangleYaoDP(w, true)
    h = fnv64(h, uint64(yao.cost))
    h = fnv64(h, yao.splitHash)

  h
