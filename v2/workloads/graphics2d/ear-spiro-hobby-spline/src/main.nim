{.push checks: off.}

import spiro
import hobby

proc glorp_heap_reset() {.importc.}
proc spiro_eval_cubic_energy_simd(
  x0, y0, x1, y1, x2, y2, x3, y3: float64,
  outLen: ptr float64,
  outQHash: ptr uint32
): float64 {.importc.}
proc c_sin(x: float64): float64 {.importc: "spiro_sin".}
proc c_cos(x: float64): float64 {.importc: "spiro_cos".}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  return (h xor v) * 1099511628211'u64

var
  gSpiroPts: array[MAX_SPIRO_PTS, SpiroCP]
  gHobbyPts: array[MAX_SPIRO_PTS, HobbyPt]
  gBeziers: array[128, BezierSeg]

proc buildSpiroContour(idx: int): (int, bool) =
  let closed = (idx and 1) == 0
  let n = 8 + (idx mod 5) * 2
  let baseR = 80.0 + float64(idx mod 4) * 15.0
  for i in 0..<n:
    let ang = 2.0 * PI * float64(i) / float64(n)
    let wobble = 1.0 + 0.25 * c_sin(ang * float64(2 + (idx mod 3))) + 0.12 * c_cos(ang * 5.0 + float64(idx))
    let r = baseR * wobble
    gSpiroPts[i].x = 200.0 + r * c_cos(ang)
    gSpiroPts[i].y = 200.0 + r * c_sin(ang)
    if not closed and (i == 0 or i == n - 1):
      gSpiroPts[i].ty = SPIRO_CORNER
    elif (i and 3) == 0:
      gSpiroPts[i].ty = SPIRO_G4
    elif (i and 3) == 1:
      gSpiroPts[i].ty = SPIRO_G2
    elif (i and 3) == 2:
      gSpiroPts[i].ty = SPIRO_LEFT
    else:
      gSpiroPts[i].ty = SPIRO_RIGHT
  return (n, closed)

proc buildHobbyContour(idx: int): (int, bool, float64, float64) =
  let closed = (idx and 1) == 1
  let n = 10 + (idx mod 6)
  let tension = 0.85 + float64(idx mod 5) * 0.22
  for i in 0..<n:
    let ang = 2.0 * PI * float64(i) / float64(n)
    let r = 90.0 + 28.0 * c_cos(ang * 3.0 + float64(idx) * 0.5)
    gHobbyPts[i].x = 200.0 + r * c_cos(ang)
    gHobbyPts[i].y = 200.0 + r * c_sin(ang)
    gHobbyPts[i].alpha = tension + 0.1 * float64(i and 1)
    gHobbyPts[i].beta  = tension - 0.05 * float64((i + 1) and 1)
  return (n, closed, 1.0, 1.0)

proc evalBezierList(cnt: int, hIn: uint64): uint64 =
  var h = hIn
  var totalLen = 0.0
  var totalEnergy = 0.0
  for i in 0..<cnt:
    let b = addr gBeziers[i]
    var segLen = 0.0
    var qh: uint32 = 0
    let e = spiro_eval_cubic_energy_simd(
      b.x0, b.y0, b.x1, b.y1, b.x2, b.y2, b.x3, b.y3,
      addr segLen, addr qh
    )
    totalLen += segLen
    totalEnergy += e
    h = (h xor uint64(qh)) * 1099511628211'u64
  h = (h xor uint64(int64(totalLen * 100.0))) * 1099511628211'u64
  h = (h xor uint64(int64(totalEnergy * 1000.0))) * 1099511628211'u64
  return h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  for idx in 0..<14:
    let (sn, sClosed) = buildSpiroContour(idx)
    let sCnt = solve_spiro(addr gSpiroPts, sn, sClosed, addr gBeziers)
    h = (h xor uint64(sCnt)) * 1099511628211'u64
    h = evalBezierList(sCnt, h)

    let (hn, hClosed, c0, c1) = buildHobbyContour(idx)
    let hCnt = solve_hobby(addr gHobbyPts, hn, hClosed, c0, c1, addr gBeziers)
    h = (h xor uint64(hCnt)) * 1099511628211'u64
    h = evalBezierList(hCnt, h)

  return h
