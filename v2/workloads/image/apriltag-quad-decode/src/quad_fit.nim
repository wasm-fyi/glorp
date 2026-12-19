import union_find

type
  Quad2D* = object
    corners*: array[4, tuple[x, y: float32]]
    area*: float32
    valid*: bool

proc april_sqrtf(x: float32): float32 {.importc, cdecl.}

proc sqrtF32*(x: float32): float32 {.inline.} =
  result = april_sqrtf(x)

# Fast monotone pseudo-angle in [0, 4) for sorting boundary points around centroid
proc pseudoAngle(dx, dy: float32): float32 {.inline.} =
  let ax = if dx < 0.0'f32: -dx else: dx
  let ay = if dy < 0.0'f32: -dy else: dy
  let denom = ax + ay
  if denom < 1e-6'f32: return 0.0'f32
  var p = dx / denom
  if dy < 0.0'f32:
    result = p - 1.0'f32
  else:
    result = 1.0'f32 - p

type
  LineFit* = object
    nx*, ny*, d*: float32
    mse*: float32

proc fitLineSegment(pts: openArray[EdgePt]; s, count: int32; nTotal: int32): LineFit =
  var mx = 0.0'f32
  var my = 0.0'f32
  for k in 0 ..< count:
    let p = pts[(s + k) mod nTotal]
    mx += p.x
    my += p.y
  let invN = 1.0'f32 / float32(count)
  mx *= invN
  my *= invN

  var cxx = 0.0'f32
  var cxy = 0.0'f32
  var cyy = 0.0'f32
  for k in 0 ..< count:
    let p = pts[(s + k) mod nTotal]
    let dx = p.x - mx
    let dy = p.y - my
    cxx += dx * dx
    cxy += dx * dy
    cyy += dy * dy

  # Smallest eigenvalue of 2x2 covariance gives normal (nx, ny)
  let trace = cxx + cyy
  let diff = cxx - cyy
  let disc = sqrtF32(diff * diff + 4.0'f32 * cxy * cxy)
  let lambdaMin = 0.5'f32 * (trace - disc)
  var nx = -cxy
  var ny = cxx - lambdaMin
  if (nx * nx + ny * ny) < 1e-9'f32:
    nx = cyy - lambdaMin
    ny = -cxy
  let norm = sqrtF32(nx * nx + ny * ny)
  if norm > 1e-9'f32:
    nx /= norm
    ny /= norm
  else:
    nx = 1.0'f32
    ny = 0.0'f32
  result.nx = nx
  result.ny = ny
  result.d = nx * mx + ny * my
  result.mse = if lambdaMin > 0.0'f32: lambdaMin * invN else: 0.0'f32

proc intersectLines(a, b: LineFit; ok: var bool): tuple[x, y: float32] =
  let det = a.nx * b.ny - a.ny * b.nx
  if (if det < 0.0'f32: -det else: det) < 1e-4'f32:
    ok = false
    return (0.0'f32, 0.0'f32)
  ok = true
  let invDet = 1.0'f32 / det
  result.x = (a.d * b.ny - a.ny * b.d) * invDet
  result.y = (a.nx * b.d - a.d * b.nx) * invDet

proc fitQuadFromCluster*(cs: var ClusterSet; clIdx: int32): Quad2D =
  result.valid = false
  let cl = cs.clusters[clIdx]
  let n = cl.count
  if n < 20: return

  # Copy cluster points to scratch & compute centroid
  var pts: array[600, EdgePt]
  var ang: array[600, float32]
  var cx = 0.0'f32
  var cy = 0.0'f32
  for i in 0 ..< n:
    let p = cs.pts[cl.startIdx + i]
    pts[i] = p
    cx += p.x
    cy += p.y
  cx /= float32(n)
  cy /= float32(n)

  for i in 0 ..< n:
    ang[i] = pseudoAngle(pts[i].x - cx, pts[i].y - cy)

  # Insertion sort by pseudo-angle around centroid (n <= 600, fast & deterministic)
  for i in 1 ..< n:
    let ka = ang[i]
    let kp = pts[i]
    var j = i - 1
    while j >= 0 and ang[j] > ka:
      ang[j + 1] = ang[j]
      pts[j + 1] = pts[j]
      j -= 1
    ang[j + 1] = ka
    pts[j + 1] = kp

  # Compute local curvature / line-fit error over sliding window of size W to find 4 corners
  let w = max(3'i32, min(7'i32, n div 10))
  var errs: array[600, float32]
  for i in 0 ..< n:
    let lf = fitLineSegment(pts, (i - w + n) mod n, 2 * w + 1, n)
    errs[i] = lf.mse

  # Pick 4 best separated corner peaks (spacing >= n/8)
  var cornersIdx: array[4, int32]
  let minSep = max(3'i32, n div 7)
  for c in 0 ..< 4:
    var bestIdx = -1'i32
    var bestErr = -1.0'f32
    for i in 0 ..< n:
      var tooClose = false
      for p in 0 ..< c:
        var d = abs(i - cornersIdx[p])
        if d > n - d: d = n - d
        if d < minSep:
          tooClose = true
          break
      if not tooClose and errs[i] > bestErr:
        bestErr = errs[i]
        bestIdx = i
    if bestIdx < 0: return
    cornersIdx[c] = bestIdx

  # Sort the 4 corner indices in ring order
  for i in 1 ..< 4:
    let v = cornersIdx[i]
    var j = i - 1
    while j >= 0 and cornersIdx[j] > v:
      cornersIdx[j + 1] = cornersIdx[j]
      j -= 1
    cornersIdx[j + 1] = v

  # Fit 4 edge lines between consecutive corners (skipping 10% near corners)
  var lines: array[4, LineFit]
  for e in 0 ..< 4:
    let i0 = cornersIdx[e]
    let i1 = cornersIdx[(e + 1) and 3]
    let span = (i1 - i0 + n) mod n
    if span < 4: return
    let trim = max(1'i32, span div 8)
    let segLen = span - 2 * trim
    if segLen < 3: return
    lines[e] = fitLineSegment(pts, (i0 + trim) mod n, segLen, n)

  # Intersect adjacent fitted lines to get subpixel quad corners (in full-res 2x coords!)
  for e in 0 ..< 4:
    var ok = false
    let pt = intersectLines(lines[e], lines[(e + 1) and 3], ok)
    if not ok: return
    result.corners[e] = (x: pt.x * 2.0'f32, y: pt.y * 2.0'f32)

  # Check convexity and shoelace area
  var area2 = 0.0'f32
  var posCross = 0
  var negCross = 0
  for e in 0 ..< 4:
    let p0 = result.corners[e]
    let p1 = result.corners[(e + 1) and 3]
    let p2 = result.corners[(e + 2) and 3]
    area2 += p0.x * p1.y - p1.x * p0.y
    let cross = (p1.x - p0.x) * (p2.y - p1.y) - (p1.y - p0.y) * (p2.x - p1.x)
    if cross > 0.0'f32: posCross += 1
    elif cross < 0.0'f32: negCross += 1

  if posCross != 4 and negCross != 4: return
  let area = 0.5'f32 * (if area2 < 0.0'f32: -area2 else: area2)
  if area < 144.0'f32 or area > 12000.0'f32: return

  # Ensure consistent CCW winding
  if area2 < 0.0'f32:
    let tmp = result.corners[1]
    result.corners[1] = result.corners[3]
    result.corners[3] = tmp

  result.area = area
  result.valid = true
