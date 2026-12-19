const
  GridW* = 160
  GridH* = 160
  NumBalls* = 12
  CellStep* = 4
  CellsW* = GridW div CellStep
  CellsH* = GridH div CellStep

proc cSqrtf(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}

type
  Ball* = object
    x*, y*: float32
    vx*, vy*: float32
    r2*: float32
    cr*, cg*, cb*: float32

  MetaballField* = object
    balls*: array[NumBalls, Ball]
    field*: array[GridW * GridH, float32]
    rgba*: array[GridW * GridH * 4, uint8]
    contourSegments*: uint32
    contourLengthQ8*: uint32

proc clamp01(v: float32): float32 {.inline.} =
  if v < 0.0'f32: 0.0'f32
  elif v > 1.0'f32: 1.0'f32
  else: v

proc clampU8(v: float32): uint8 {.inline.} =
  if v <= 0.0'f32: 0'u8
  elif v >= 255.0'f32: 255'u8
  else: uint8(v + 0.5'f32)

proc smoothstep(e0, e1, x: float32): float32 {.inline.} =
  let t = clamp01((x - e0) / (e1 - e0))
  t * t * (3.0'f32 - 2.0'f32 * t)

proc initScene*(mf: var MetaballField) =
  const radii: array[NumBalls, float32] = [
    18.0'f32, 15.0, 14.0, 16.5, 13.0, 19.0,
    12.5, 15.5, 17.0, 11.5, 14.5, 16.0
  ]
  for i in 0 ..< NumBalls:
    mf.balls[i] = Ball(
      x: 24.0'f32 + float32((i * 37) mod 112),
      y: 24.0'f32 + float32((i * 53) mod 112),
      vx: (if (i and 1) == 0: 1.0'f32 else: -1.0'f32) * (2.2'f32 + float32(i mod 4) * 0.7'f32),
      vy: (if (i and 2) == 0: 1.0'f32 else: -1.0'f32) * (1.8'f32 + float32((i + 1) mod 5) * 0.6'f32),
      r2: radii[i] * radii[i],
      cr: 0.25'f32 + 0.70'f32 * float32((i * 3) mod 5) / 4.0'f32,
      cg: 0.35'f32 + 0.60'f32 * float32((i * 2 + 1) mod 5) / 4.0'f32,
      cb: 0.45'f32 + 0.55'f32 * float32((i + 3) mod 5) / 4.0'f32
    )

proc stepBalls*(mf: var MetaballField, dt: float32) =
  let margin = 16.0'f32
  let maxX = float32(GridW) - margin
  let maxY = float32(GridH) - margin
  for i in 0 ..< NumBalls:
    mf.balls[i].x += mf.balls[i].vx * dt
    mf.balls[i].y += mf.balls[i].vy * dt
    if mf.balls[i].x < margin:
      mf.balls[i].x = margin + (margin - mf.balls[i].x)
      mf.balls[i].vx = -mf.balls[i].vx
    elif mf.balls[i].x > maxX:
      mf.balls[i].x = maxX - (mf.balls[i].x - maxX)
      mf.balls[i].vx = -mf.balls[i].vx
    if mf.balls[i].y < margin:
      mf.balls[i].y = margin + (margin - mf.balls[i].y)
      mf.balls[i].vy = -mf.balls[i].vy
    elif mf.balls[i].y > maxY:
      mf.balls[i].y = maxY - (mf.balls[i].y - maxY)
      mf.balls[i].vy = -mf.balls[i].vy

proc evalAndShade*(mf: var MetaballField) =
  const threshold = 1.0'f32
  # Light direction normalized ~( -0.45, -0.55, 0.70 )
  const lx = -0.451'f32
  const ly = -0.551'f32
  const lz = 0.701'f32
  # Half-vector with view (0, 0, 1)
  const hx = -0.244'f32
  const hy = -0.298'f32
  const hz = 0.923'f32

  for y in 0 ..< GridH:
    let py = float32(y) + 0.5'f32
    for x in 0 ..< GridW:
      let px = float32(x) + 0.5'f32
      var f = 0.0'f32
      var gx = 0.0'f32
      var gy = 0.0'f32
      var wr = 0.0'f32
      var wg = 0.0'f32
      var wb = 0.0'f32

      for i in 0 ..< NumBalls:
        let dx = px - mf.balls[i].x
        let dy = py - mf.balls[i].y
        let d2 = dx * dx + dy * dy + 1.0'f32
        let inv = 1.0'f32 / d2
        let contrib = mf.balls[i].r2 * inv
        f += contrib
        let gFactor = -2.0'f32 * contrib * inv
        gx += gFactor * dx
        gy += gFactor * dy
        wr += contrib * mf.balls[i].cr
        wg += contrib * mf.balls[i].cg
        wb += contrib * mf.balls[i].cb

      let fIdx = y * GridW + x
      mf.field[fIdx] = f

      let gradMag = cSqrtf(gx * gx + gy * gy + 1e-8'f32)
      # Approximate Euclidean signed distance to iso-surface F = threshold
      let signedDist = (f - threshold) / (gradMag + 1e-3'f32)
      let cov = smoothstep(-0.85'f32, 0.85'f32, signedDist)

      # Background dark grid
      let bgR = 14.0'f32 + float32(x and 15) * 0.4'f32
      let bgG = 18.0'f32 + float32(y and 15) * 0.4'f32
      let bgB = 28.0'f32

      var outR = bgR
      var outG = bgG
      var outB = bgB

      if cov > 0.001'f32:
        let invF = if f > 1e-5'f32: 1.0'f32 / f else: 0.0'f32
        let baseR = wr * invF
        let baseG = wg * invF
        let baseB = wb * invF

        # Surface normal from implicit gradient
        let nz = 0.08'f32
        let nLen = cSqrtf(gx * gx + gy * gy + nz * nz)
        let nx = -gx / nLen
        let ny = -gy / nLen
        let nzv = nz / nLen

        let ndl = clamp01(nx * lx + ny * ly + nzv * lz)
        let ndh = clamp01(nx * hx + ny * hy + nzv * hz)
        let ndh2 = ndh * ndh
        let ndh4 = ndh2 * ndh2
        let spec = ndh4 * ndh4 * 0.85'f32
        let rim = (1.0'f32 - nzv) * (1.0'f32 - nzv) * 0.55'f32

        let surfR = clamp01(baseR * (0.28'f32 + 0.72'f32 * ndl) + spec + rim * 0.45'f32) * 255.0'f32
        let surfG = clamp01(baseG * (0.28'f32 + 0.72'f32 * ndl) + spec + rim * 0.75'f32) * 255.0'f32
        let surfB = clamp01(baseB * (0.28'f32 + 0.72'f32 * ndl) + spec + rim * 1.00'f32) * 255.0'f32

        let invC = 1.0'f32 - cov
        outR = surfR * cov + bgR * invC
        outG = surfG * cov + bgG * invC
        outB = surfB * cov + bgB * invC

      let pIdx = fIdx * 4
      mf.rgba[pIdx + 0] = clampU8(outR)
      mf.rgba[pIdx + 1] = clampU8(outG)
      mf.rgba[pIdx + 2] = clampU8(outB)
      mf.rgba[pIdx + 3] = 255'u8

proc interpEdge(v0, v1, threshold: float32): float32 {.inline.} =
  let denom = v1 - v0
  if denom > -1e-6'f32 and denom < 1e-6'f32:
    return 0.5'f32
  clamp01((threshold - v0) / denom)

proc extractMarchingSquares*(mf: var MetaballField) =
  const threshold = 1.0'f32
  var segs: uint32 = 0
  var totalLen: float32 = 0.0'f32

  for cy in 0 ..< (CellsH - 1):
    let y0 = cy * CellStep
    let y1 = y0 + CellStep
    for cx in 0 ..< (CellsW - 1):
      let x0 = cx * CellStep
      let x1 = x0 + CellStep

      let f00 = mf.field[y0 * GridW + x0]
      let f10 = mf.field[y0 * GridW + x1]
      let f11 = mf.field[y1 * GridW + x1]
      let f01 = mf.field[y1 * GridW + x0]

      var mask = 0
      if f00 >= threshold: mask = mask or 1
      if f10 >= threshold: mask = mask or 2
      if f11 >= threshold: mask = mask or 4
      if f01 >= threshold: mask = mask or 8

      if mask == 0 or mask == 15:
        continue

      # Interpolated edge crossings: top(0), right(1), bottom(2), left(3)
      let ex0 = float32(x0) + interpEdge(f00, f10, threshold) * float32(CellStep)
      let ey0 = float32(y0)
      let ex1 = float32(x1)
      let ey1 = float32(y0) + interpEdge(f10, f11, threshold) * float32(CellStep)
      let ex2 = float32(x0) + interpEdge(f01, f11, threshold) * float32(CellStep)
      let ey2 = float32(y1)
      let ex3 = float32(x0)
      let ey3 = float32(y0) + interpEdge(f00, f01, threshold) * float32(CellStep)

      template addSeg(ax, ay, bx, by: float32) =
        let dx = bx - ax
        let dy = by - ay
        totalLen += cSqrtf(dx * dx + dy * dy)
        inc segs

      case mask
      of 1, 14: addSeg(ex3, ey3, ex0, ey0)
      of 2, 13: addSeg(ex0, ey0, ex1, ey1)
      of 3, 12: addSeg(ex3, ey3, ex1, ey1)
      of 4, 11: addSeg(ex1, ey1, ex2, ey2)
      of 5:
        let center = 0.25'f32 * (f00 + f10 + f11 + f01)
        if center >= threshold:
          addSeg(ex3, ey3, ex2, ey2)
          addSeg(ex0, ey0, ex1, ey1)
        else:
          addSeg(ex3, ey3, ex0, ey0)
          addSeg(ex1, ey1, ex2, ey2)
      of 6, 9: addSeg(ex0, ey0, ex2, ey2)
      of 7, 8: addSeg(ex3, ey3, ex2, ey2)
      of 10:
        let center = 0.25'f32 * (f00 + f10 + f11 + f01)
        if center >= threshold:
          addSeg(ex0, ey0, ex3, ey3)
          addSeg(ex1, ey1, ex2, ey2)
        else:
          addSeg(ex0, ey0, ex1, ey1)
          addSeg(ex3, ey3, ex2, ey2)
      else: discard

  mf.contourSegments += segs
  mf.contourLengthQ8 += uint32(totalLen * 256.0'f32)
