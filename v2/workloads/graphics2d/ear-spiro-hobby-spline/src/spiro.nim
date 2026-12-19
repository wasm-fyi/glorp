{.push checks: off.}

# Raph Levien's Spiro Euler-Spiral Clothoid Spline Solver

import band_solver

const
  SPIRO_CORNER* = 0
  SPIRO_G4*     = 1
  SPIRO_G2*     = 2
  SPIRO_LEFT*   = 3
  SPIRO_RIGHT*  = 4
  SPIRO_ANCHOR* = 5
  SPIRO_HANDLE* = 6

  MAX_SPIRO_PTS* = 32
  PI* = 3.14159265358979323846

type
  SpiroCP* = object
    x*: float64
    y*: float64
    ty*: int32

  SpiroSeg* = object
    x*: float64
    y*: float64
    ty*: int32
    ch*: float64
    th*: float64
    bend_th*: float64
    ks*: array[4, float64]
    seg_ch*: float64
    seg_th*: float64

  BezierSeg* = object
    x0*, y0*, x1*, y1*, x2*, y2*, x3*, y3*: float64

proc spiro_integrate_simd(ks: ptr float64, outX, outY: ptr float64) {.importc.}
proc c_hypot(x, y: float64): float64 {.importc: "spiro_hypot".}
proc c_atan2(y, x: float64): float64 {.importc: "spiro_atan2".}
proc c_sin(x: float64): float64 {.importc: "spiro_sin".}
proc c_cos(x: float64): float64 {.importc: "spiro_cos".}
proc c_fabs(x: float64): float64 {.importc: "spiro_fabs".}
proc c_fmod(x, y: float64): float64 {.importc: "spiro_fmod".}

proc mod2pi(th: float64): float64 =
  var u = th / (2.0 * PI)
  u = u - float64(int32(u))
  if u > 0.5: u -= 1.0
  elif u < -0.5: u += 1.0
  return u * (2.0 * PI)

proc spiro_ends(ks: ptr array[4, float64], ends: ptr array[2, array[4, float64]], segCh: float64) =
  var xy: array[2, float64]
  var ch, th: float64
  var l, m, r, th_even, th_odd, k0_even, k0_odd, k1_even, k1_odd, k2_even, k2_odd: float64

  spiro_integrate_simd(addr ks[0], addr xy[0], addr xy[1])
  ch = c_hypot(xy[0], xy[1])
  th = c_atan2(xy[1], xy[0])
  l = ch / segCh

  th_even = 0.5 * ks[0] + (1.0 / 48.0) * ks[2]
  th_odd  = 0.125 * ks[1] + (1.0 / 384.0) * ks[3] - th
  ends[0][0] = th_even - th_odd
  ends[1][0] = th_even + th_odd

  k0_even = l * (ks[0] + 0.125 * ks[2])
  k0_odd  = l * (0.5 * ks[1] + (1.0 / 48.0) * ks[3])
  ends[0][1] = k0_even - k0_odd
  ends[1][1] = k0_even + k0_odd

  let l2 = l * l
  k1_even = l2 * (ks[1] + 0.125 * ks[3])
  k1_odd  = l2 * 0.5 * ks[2]
  ends[0][2] = k1_even - k1_odd
  ends[1][2] = k1_even + k1_odd

  let l3 = l2 * l
  k2_even = l3 * ks[2]
  k2_odd  = l3 * 0.5 * ks[3]
  ends[0][3] = k2_even - k2_odd
  ends[1][3] = k2_even + k2_odd
  discard m; discard r

proc compute_pderivs(s: ptr SpiroSeg, ends: ptr array[2, array[4, float64]], derivs: ptr array[4, array[2, array[4, float64]]], jinc: int) =
  let recipDelta = 2e6
  let delta = 0.5 / recipDelta
  var tryKs: array[4, float64]
  var tryEnds: array[2, array[4, float64]]

  spiro_ends(addr s.ks, ends, s.seg_ch)
  for i in 0..<jinc:
    for j in 0..<4: tryKs[j] = s.ks[j]
    tryKs[i] += delta
    spiro_ends(addr tryKs, addr tryEnds, s.seg_ch)
    for k in 0..<2:
      for j in 0..<4:
        derivs[i][k][j] = (tryEnds[k][j] - ends[k][j]) * recipDelta

proc count_vec(ty: int32): int =
  case ty
  of SPIRO_G4: 4
  of SPIRO_G2: 2
  of SPIRO_LEFT, SPIRO_RIGHT: 1
  else: 0

proc setup_path(src: ptr array[MAX_SPIRO_PTS, SpiroCP], n: int, closed: bool, s: ptr array[MAX_SPIRO_PTS, SpiroSeg]): int =
  let nSeg = if closed: n else: n - 1
  for i in 0..<nSeg:
    let nextI = (i + 1) mod n
    s[i].x = src[i].x
    s[i].y = src[i].y
    s[i].ty = src[i].ty
    let dx = src[nextI].x - src[i].x
    let dy = src[nextI].y - src[i].y
    s[i].seg_ch = c_hypot(dx, dy)
    s[i].seg_th = c_atan2(dy, dx)
    for k in 0..<4: s[i].ks[k] = 0.0

  if not closed:
    s[nSeg].x = src[n - 1].x
    s[nSeg].y = src[n - 1].y
    s[nSeg].ty = src[n - 1].ty
    s[nSeg].seg_ch = 0.0
    s[nSeg].seg_th = 0.0

  var i = 0
  while i < nSeg:
    let ty0 = s[i].ty
    let ty1 = s[i + 1].ty
    if ty0 == SPIRO_ANCHOR and ty1 == SPIRO_HANDLE:
      discard
    s[i].bend_th = mod2pi(s[(i + nSeg - 1) mod nSeg].seg_th - s[i].seg_th)
    inc i

  if not closed:
    s[0].bend_th = 0.0
    s[nSeg].bend_th = 0.0

  return nSeg

proc add_mat_line(m: ptr BandMat, v: ptr array[MAX_N, float64], derivs: ptr array[4, float64], x, y: float64, j, jj, jinc, nmat: int) =
  let k = j - jj
  if j >= 0:
    let off = (k + BAND_HALF) mod BAND_WIDTH
    discard off
    var kk = k
    if kk > nmat div 2: kk -= nmat
    elif kk < -(nmat div 2): kk += nmat
    # Standard non-cyclic band indexing into BandMat
    for l in 0..<jinc:
      let col = jj + l
      let bandCol = col - j + BAND_HALF
      if bandCol >= 0 and bandCol < BAND_WIDTH:
        m.a[j][bandCol] += x * derivs[l]
  discard y

# Full Jacobian Newton-Raphson iteration for Spiro G2/G4 curves
proc spiro_iter(s: ptr array[MAX_SPIRO_PTS, SpiroSeg], nSeg: int, closed: bool, perm: ptr array[MAX_N, int32], m: ptr BandMat, v: ptr array[MAX_N, float64]): float64 =
  var nMat = 0
  var idxArr: array[MAX_SPIRO_PTS, int]
  for i in 0..<nSeg:
    idxArr[i] = nMat
    var nVec = count_vec(s[i].ty)
    if not closed and i == 0:
      nVec = 0
    nMat += nVec

  if nMat == 0 or nMat > MAX_N:
    return 0.0

  for i in 0..<nMat:
    v[i] = 0.0
    for j in 0..<BAND_WIDTH:
      m.a[i][j] = 0.0
    for j in 0..<BAND_HALF:
      m.al[i][j] = 0.0

  var ends: array[2, array[4, float64]]
  var derivs: array[4, array[2, array[4, float64]]]

  var jj = 0
  for i in 0..<nSeg:
    let ty0 = s[i].ty
    let ty1 = s[(i + 1) mod nSeg].ty
    let jinc = if (ty0 == SPIRO_G4 or ty0 == SPIRO_G2): 4 else: 2
    compute_pderivs(addr s[i], addr ends, addr derivs, jinc)

    # Left endpoint continuity equations (at knot i)
    if i > 0 or closed:
      let prevSeg = (i + nSeg - 1) mod nSeg
      let bend = mod2pi(s[i].seg_th - s[prevSeg].seg_th)
      let j = idxArr[i]
      if ty0 == SPIRO_G4:
        # Match th, k0, k1, k2 across knot i
        v[j + 0] -= ends[0][0] - bend
        v[j + 1] -= ends[0][1]
        v[j + 2] -= ends[0][2]
        v[j + 3] -= ends[0][3]
        for k in 0..<4:
          for l in 0..<jinc:
            let col = jj + l
            let bcol = col - (j + k) + BAND_HALF
            if bcol >= 0 and bcol < BAND_WIDTH:
              m.a[j + k][bcol] += derivs[l][0][k]
      elif ty0 == SPIRO_G2:
        v[j + 0] -= ends[0][0] - bend
        v[j + 1] -= ends[0][1]
        for k in 0..<2:
          for l in 0..<jinc:
            let col = jj + l
            let bcol = col - (j + k) + BAND_HALF
            if bcol >= 0 and bcol < BAND_WIDTH:
              m.a[j + k][bcol] += derivs[l][0][k]
      elif ty0 == SPIRO_LEFT or ty0 == SPIRO_RIGHT:
        v[j + 0] -= ends[0][0] - bend
        for l in 0..<jinc:
          let col = jj + l
          let bcol = col - j + BAND_HALF
          if bcol >= 0 and bcol < BAND_WIDTH:
            m.a[j][bcol] += derivs[l][0][0]

    # Right endpoint continuity equations (at knot i + 1)
    let nextI = (i + 1) mod nSeg
    if nextI > 0 or closed:
      let j = idxArr[nextI]
      if ty1 == SPIRO_G4:
        v[j + 0] += ends[1][0]
        v[j + 1] += ends[1][1]
        v[j + 2] += ends[1][2]
        v[j + 3] += ends[1][3]
        for k in 0..<4:
          for l in 0..<jinc:
            let col = jj + l
            let bcol = col - (j + k) + BAND_HALF
            if bcol >= 0 and bcol < BAND_WIDTH:
              m.a[j + k][bcol] -= derivs[l][1][k]
      elif ty1 == SPIRO_G2:
        v[j + 0] += ends[1][0]
        v[j + 1] += ends[1][1]
        for k in 0..<2:
          for l in 0..<jinc:
            let col = jj + l
            let bcol = col - (j + k) + BAND_HALF
            if bcol >= 0 and bcol < BAND_WIDTH:
              m.a[j + k][bcol] -= derivs[l][1][k]
      elif ty1 == SPIRO_LEFT or ty1 == SPIRO_RIGHT:
        v[j + 0] += ends[1][0]
        for l in 0..<jinc:
          let col = jj + l
          let bcol = col - j + BAND_HALF
          if bcol >= 0 and bcol < BAND_WIDTH:
            m.a[j][bcol] -= derivs[l][1][0]

    # Map segment unknowns into the cyclic block system matching nMat
    jj = (jj + jinc) mod nMat

  # Regularize diagonal slightly to guarantee conditioning even at corner/open boundaries
  for i in 0..<nMat:
    if c_fabs(m.a[i][BAND_HALF]) < 1e-12:
      m.a[i][BAND_HALF] = 1.0

  bandec(m, perm, nMat)
  banbks(m, perm, nMat, v)

  var norm = 0.0
  jj = 0
  for i in 0..<nSeg:
    let ty0 = s[i].ty
    let jinc = if (ty0 == SPIRO_G4 or ty0 == SPIRO_G2): 4 else: 2
    for l in 0..<jinc:
      let col = (jj + l) mod nMat
      let d = v[col]
      s[i].ks[l] += 0.85 * d
      norm += d * d
    jj = (jj + jinc) mod nMat

  return norm

var g_bandMat: BandMat
var g_perm: array[MAX_N, int32]
var g_rhs: array[MAX_N, float64]
var g_segs: array[MAX_SPIRO_PTS, SpiroSeg]

proc spiro_seg_to_beziers*(
    ks: ptr array[4, float64],
    x0, y0, x1, y1: float64,
    outBeziers: ptr array[128, BezierSeg],
    outCount: ptr int,
    depth: int
) =
  let ch = c_hypot(x1 - x0, y1 - y0)
  let bend = c_fabs(ks[0]) + c_fabs(ks[1]) * 0.5 + c_fabs(ks[2]) * 0.125
  if depth >= 3 or (bend < 0.85 and ch < 40.0):
    if outCount[] < 128:
      let th = c_atan2(y1 - y0, x1 - x0)
      let scale = ch / 3.0
      var ends: array[2, array[4, float64]]
      var ktmp = ks[]
      spiro_ends(addr ktmp, addr ends, ch)
      let th0 = th - ends[0][0]
      let th1 = th + ends[1][0]
      let idx = outCount[]
      outBeziers[idx] = BezierSeg(
        x0: x0, y0: y0,
        x1: x0 + scale * c_cos(th0), y1: y0 + scale * c_sin(th0),
        x2: x1 - scale * c_cos(th1), y2: y1 - scale * c_sin(th1),
        x3: x1, y3: y1
      )
      outCount[] = idx + 1
    return

  # Split clothoid at s = 0 (midpoint of [-0.5, 0.5]) into [-0.5, 0] and [0, 0.5]
  var xy: array[2, float64]
  var kHalf: array[4, float64]
  for j in 0..<4: kHalf[j] = ks[j]
  # Evaluate midpoint displacement along unit chord
  var ksSub: array[4, float64]
  ksSub[0] = 0.5 * ks[0] - 0.125 * ks[1] + (1.0 / 64.0) * ks[2] - (1.0 / 768.0) * ks[3]
  ksSub[1] = 0.25 * ks[1] - (1.0 / 16.0) * ks[2] + (1.0 / 128.0) * ks[3]
  ksSub[2] = 0.125 * ks[2] - (1.0 / 32.0) * ks[3]
  ksSub[3] = 0.0625 * ks[3]

  spiro_integrate_simd(addr ks[0], addr xy[0], addr xy[1])
  let xm = 0.5 * (x0 + x1) - 0.125 * (y1 - y0) * (ks[0] + 0.125 * ks[2])
  let ym = 0.5 * (y0 + y1) + 0.125 * (x1 - x0) * (ks[0] + 0.125 * ks[2])

  var ksRight: array[4, float64]
  ksRight[0] = 0.5 * ks[0] + 0.125 * ks[1] + (1.0 / 64.0) * ks[2] + (1.0 / 768.0) * ks[3]
  ksRight[1] = 0.25 * ks[1] + (1.0 / 16.0) * ks[2] + (1.0 / 128.0) * ks[3]
  ksRight[2] = 0.125 * ks[2] + (1.0 / 32.0) * ks[3]
  ksRight[3] = 0.0625 * ks[3]

  spiro_seg_to_beziers(addr ksSub, x0, y0, xm, ym, outBeziers, outCount, depth + 1)
  spiro_seg_to_beziers(addr ksRight, xm, ym, x1, y1, outBeziers, outCount, depth + 1)

proc solve_spiro*(
    pts: ptr array[MAX_SPIRO_PTS, SpiroCP],
    n: int,
    closed: bool,
    outBeziers: ptr array[128, BezierSeg]
): int =
  let nSeg = setup_path(pts, n, closed, addr g_segs)
  if nSeg <= 0: return 0

  for iter in 0..<18:
    let norm = spiro_iter(addr g_segs, nSeg, closed, addr g_perm, addr g_bandMat, addr g_rhs)
    if norm < 1e-12:
      break

  var bezCount = 0
  for i in 0..<nSeg:
    let nextI = (i + 1) mod n
    spiro_seg_to_beziers(
      addr g_segs[i].ks,
      g_segs[i].x, g_segs[i].y,
      pts[nextI].x, pts[nextI].y,
      outBeziers, addr bezCount, 0
    )
  return bezCount
