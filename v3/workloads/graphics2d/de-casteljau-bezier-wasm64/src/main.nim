import bezier
import arclut

proc glorp_heap_reset() {.importc: "glorp_heap_reset".}

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in [0'u32, 8, 16, 24, 32, 40, 48, 56]:
    acc = acc xor ((v shr s) and 0xFF'u64)
    acc *= 1099511628211'u64
  acc

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fabs(v: float64): float64 {.inline.} =
  if v < 0.0: -v else: v

var gLut: ArcLut
var gResampled: array[128, Vec2]

proc verifyGoldenBeziers(checksum: var uint64): bool =
  # 1. Collinear cubic diagonal (0,0) -> (100,100) collapses cleanly to 2 points
  let lineC = CubicBezier(
    p0: Vec2(x: 0.0, y: 0.0),
    p1: Vec2(x: 100.0 / 3.0, y: 100.0 / 3.0),
    p2: Vec2(x: 200.0 / 3.0, y: 200.0 / 3.0),
    p3: Vec2(x: 100.0, y: 100.0)
  )
  let nLine = flattenCubic(lineC, 0.1, gLut.samples)
  if nLine != 2: return false
  buildArcLut(gLut, nLine)
  if fabs(gLut.totalLen - 100.0 * fsqrtNr(2.0)) > 1e-6: return false

  # 2. Quadratic parabola P0=(0,0), P1=(0.5,0), P2=(1,1) -> exact arc length ~1.4789428575
  let para = QuadBezier(
    p0: Vec2(x: 0.0, y: 0.0),
    p1: Vec2(x: 0.5, y: 0.0),
    p2: Vec2(x: 1.0, y: 1.0)
  )
  let nPara = flattenQuad(para, 1e-4, gLut.samples)
  buildArcLut(gLut, nPara)
  if fabs(gLut.totalLen - 1.4789428575) > 2e-3: return false

  # 3. Symmetric S-curve with inflection at t=0.5 + uniform arc-length resampling
  let scurve = CubicBezier(
    p0: Vec2(x: 0.0, y: 0.0),
    p1: Vec2(x: 100.0, y: 120.0),
    p2: Vec2(x: 0.0, y: 120.0),
    p3: Vec2(x: 100.0, y: 0.0)
  )
  let nS = flattenCubic(scurve, 0.05, gLut.samples)
  if nS < 16: return false
  buildArcLut(gLut, nS)
  let nRes = resampleCubicUniform(scurve, gLut, 33, gResampled)
  if nRes != 33: return false
  # Midpoint of symmetric curve at s = L/2 must be at x = 50.0
  if fabs(gResampled[16].x - 50.0) > 0.2: return false

  checksum = fnv1a64U64(checksum, uint64(nPara) shl 32 or uint64(nS))
  checksum = fnv1a64U64(checksum, uint64(int64(gLut.totalLen * 1024.0)))
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var checksum = 14695981039346656037'u64
  if not verifyGoldenBeziers(checksum):
    return 0xDEAD0001'u64

  var rng = 0x9e3779b97f4a7c15'u64
  for round in 0 ..< 24:
    let tol = 0.05 + float64(round and 3) * 0.05
    if (round and 1) == 0:
      let c = CubicBezier(
        p0: Vec2(x: float64(splitmix64(rng) mod 200), y: float64(splitmix64(rng) mod 200)),
        p1: Vec2(x: float64(splitmix64(rng) mod 400) - 100.0, y: float64(splitmix64(rng) mod 400) - 100.0),
        p2: Vec2(x: float64(splitmix64(rng) mod 400) - 100.0, y: float64(splitmix64(rng) mod 400) - 100.0),
        p3: Vec2(x: float64(splitmix64(rng) mod 200) + 100.0, y: float64(splitmix64(rng) mod 200) + 100.0)
      )
      let n = flattenCubic(c, tol, gLut.samples)
      buildArcLut(gLut, n)
      let nr = resampleCubicUniform(c, gLut, 64, gResampled)
      checksum = fnv1a64U64(checksum, uint64(n) shl 16 or uint64(nr))
      checksum = fnv1a64U64(checksum, uint64(int64(gLut.totalLen * 256.0)))
      for i in 0 ..< nr:
        let qx = uint64(int64(gResampled[i].x * 256.0))
        let qy = uint64(int64(gResampled[i].y * 256.0))
        checksum = fnv1a64U64(checksum, (qx shl 32) xor qy)
    else:
      let q = QuadBezier(
        p0: Vec2(x: float64(splitmix64(rng) mod 250), y: float64(splitmix64(rng) mod 250)),
        p1: Vec2(x: float64(splitmix64(rng) mod 450) - 100.0, y: float64(splitmix64(rng) mod 450) - 100.0),
        p2: Vec2(x: float64(splitmix64(rng) mod 250) + 80.0, y: float64(splitmix64(rng) mod 250) + 80.0)
      )
      let n = flattenQuad(q, tol, gLut.samples)
      buildArcLut(gLut, n)
      checksum = fnv1a64U64(checksum, uint64(n))
      checksum = fnv1a64U64(checksum, uint64(int64(gLut.totalLen * 256.0)))
      for k in 0 ..< 32:
        let s = gLut.totalLen * (float64(k) / 31.0)
        let t = lookupTByArcLength(gLut, s)
        let p = evalQuad(q, t)
        let qx = uint64(int64(p.x * 256.0))
        let qy = uint64(int64(p.y * 256.0))
        checksum = fnv1a64U64(checksum, (qx shl 32) xor qy)

  checksum
