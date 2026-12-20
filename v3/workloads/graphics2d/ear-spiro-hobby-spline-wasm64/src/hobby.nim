{.push checks: off.}

# John Hobby's Mock-Cubic Spline Solver (METAFONT / MetaPost Algorithm)

import band_solver
import spiro

proc c_hypot(x, y: float64): float64 {.importc: "spiro_hypot".}
proc c_atan2(y, x: float64): float64 {.importc: "spiro_atan2".}
proc c_sin(x: float64): float64 {.importc: "spiro_sin".}
proc c_cos(x: float64): float64 {.importc: "spiro_cos".}
proc c_fabs(x: float64): float64 {.importc: "spiro_fabs".}
proc c_sqrt(x: float64): float64 {.importc: "spiro_sqrt".}

type
  HobbyPt* = object
    x*: float64
    y*: float64
    alpha*: float64 # outgoing tension
    beta*: float64  # incoming tension

proc normAngle(a: float64): float64 =
  var x = a
  while x > PI: x -= 2.0 * PI
  while x <= -PI: x += 2.0 * PI
  return x

proc hobbyRho(theta, phi: float64): float64 =
  let st = c_sin(theta)
  let ct = c_cos(theta)
  let sp = c_sin(phi)
  let cp = c_cos(phi)
  let sq2 = 1.4142135623730950488
  let sq5 = 2.2360679774997896964
  let a = 0.5 * (sq5 - 1.0) # 1 / phi_golden
  let b = 0.5 * (3.0 - sq5)
  let num = 2.0 + sq2 * (st - sp / 16.0) * (sp - st / 16.0) * (ct - cp)
  let den = 3.0 * (1.0 + a * ct + b * cp)
  if c_fabs(den) < 1e-9: return 1.0
  return num / den

proc solve_hobby*(
    pts: ptr array[MAX_SPIRO_PTS, HobbyPt],
    n: int,
    closed: bool,
    curlStart: float64,
    curlEnd: float64,
    outBeziers: ptr array[128, BezierSeg]
): int =
  if n < 2 or n > MAX_N: return 0
  let nSeg = if closed: n else: n - 1

  var dx, dy, d, chordAng, psi: array[MAX_N, float64]
  for i in 0..<nSeg:
    let j = (i + 1) mod n
    dx[i] = pts[j].x - pts[i].x
    dy[i] = pts[j].y - pts[i].y
    d[i] = c_hypot(dx[i], dy[i])
    if d[i] < 1e-9: d[i] = 1e-9
    chordAng[i] = c_atan2(dy[i], dx[i])

  for i in 0..<n:
    if closed or (i > 0 and i < n - 1):
      let prev = (i + nSeg - 1) mod nSeg
      psi[i] = normAngle(chordAng[i] - chordAng[prev])
    else:
      psi[i] = 0.0

  var a, b, c, rhs: array[MAX_N, float64]

  for i in 0..<n:
    if not closed and i == 0:
      let a0 = pts[0].alpha
      let b1 = pts[1].beta
      let xi = (a0 * a0 * curlStart) / (b1 * b1)
      a[0] = 0.0
      b[0] = a0 * xi + 3.0 - b1
      c[0] = (3.0 - a0) * xi + b1
      rhs[0] = -c[0] * psi[1]
    elif not closed and i == n - 1:
      let an = pts[n - 2].alpha
      let bn = pts[n - 1].beta
      let xi = (bn * bn * curlEnd) / (an * an)
      a[n - 1] = 3.0 - an + bn * xi
      b[n - 1] = an + (3.0 - bn) * xi
      c[n - 1] = 0.0
      rhs[n - 1] = 0.0
    else:
      let prev = (i + nSeg - 1) mod nSeg
      let curr = i mod nSeg
      let ap = pts[prev].alpha
      let bi = pts[i].beta
      let ai = pts[i].alpha
      let bn = pts[(i + 1) mod n].beta

      let dPrev = d[prev]
      let dCurr = d[curr]

      let A = ap / (bi * bi * dPrev)
      let B1 = (3.0 - ap) / (bi * bi * dPrev)
      let B2 = (3.0 - bn) / (ai * ai * dCurr)
      let C = bn / (ai * ai * dCurr)

      a[i] = A
      b[i] = B1 + B2
      c[i] = C
      rhs[i] = -B1 * psi[i] - C * psi[(i + 1) mod n]

  if closed:
    solveCyclicTridiagonal(addr a, addr b, addr c, addr rhs, n)
  else:
    solveTridiagonal(addr a, addr b, addr c, addr rhs, n)

  var count = 0
  for i in 0..<nSeg:
    let j = (i + 1) mod n
    let theta = rhs[i]
    let phi = -psi[j] - rhs[j]
    let r = hobbyRho(theta, phi) / pts[i].alpha
    let s = hobbyRho(phi, theta) / pts[j].beta

    let ang0 = chordAng[i] + theta
    let ang1 = chordAng[i] - phi
    let len3 = d[i] / 3.0

    let x0 = pts[i].x
    let y0 = pts[i].y
    let x3 = pts[j].x
    let y3 = pts[j].y
    let x1 = x0 + len3 * r * c_cos(ang0)
    let y1 = y0 + len3 * r * c_sin(ang0)
    let x2 = x3 - len3 * s * c_cos(ang1)
    let y2 = y3 - len3 * s * c_sin(ang1)

    if count < 128:
      outBeziers[count] = BezierSeg(x0: x0, y0: y0, x1: x1, y1: y1, x2: x2, y2: y2, x3: x3, y3: y3)
      inc count
  return count
