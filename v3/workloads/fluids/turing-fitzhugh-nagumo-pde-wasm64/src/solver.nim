{.push checks: off.}

import grid

type
  SpiralStats* = object
    tipsDetected*: uint32
    excitedCells*: uint32
    minU*: float64
    maxU*: float64
    l2U*: float64
    l2V*: float64

proc evalRhs*(uArr, vArr: array[GridCells, float64]; p: FhnParams;
              duOut, dvOut: var array[GridCells, float64]) =
  let inv6Dx2 = 1.0 / (6.0 * p.dx * p.dx)
  for y in 0 ..< GridN:
    let row = y * GridN
    for x in 0 ..< GridN:
      let i = row + x
      let u = uArr[i]
      let v = vArr[i]
      let lapU = laplacian9(uArr, x, y, inv6Dx2)
      let lapV = laplacian9(vArr, x, y, inv6Dx2)
      duOut[i] = p.du * lapU + u - (u * u * u) * (1.0 / 3.0) - v
      dvOut[i] = p.dv * lapV + p.eps * (u + p.a - p.b * v)

proc stepHeun*(g: var FhnGrid; p: FhnParams) =
  # Stage 1: k1 = F(u0, v0), predictor u1 = u0 + dt * k1
  evalRhs(g.u0, g.v0, p, g.ku, g.kv)
  for i in 0 ..< GridCells:
    g.u1[i] = g.u0[i] + p.dt * g.ku[i]
    g.v1[i] = g.v0[i] + p.dt * g.kv[i]

  # Stage 2: u0 <- u0 + 0.5 * dt * (k1 + F(u1, v1))
  let inv6Dx2 = 1.0 / (6.0 * p.dx * p.dx)
  let halfDt = 0.5 * p.dt
  for y in 0 ..< GridN:
    let row = y * GridN
    for x in 0 ..< GridN:
      let i = row + x
      let u = g.u1[i]
      let v = g.v1[i]
      let lapU = laplacian9(g.u1, x, y, inv6Dx2)
      let lapV = laplacian9(g.v1, x, y, inv6Dx2)
      let k2u = p.du * lapU + u - (u * u * u) * (1.0 / 3.0) - v
      let k2v = p.dv * lapV + p.eps * (u + p.a - p.b * v)
      g.u0[i] = g.u0[i] + halfDt * (g.ku[i] + k2u)
      g.v0[i] = g.v0[i] + halfDt * (g.kv[i] + k2v)

proc hasSignChange(a, b, c, d: float64): bool {.inline.} =
  let hasPos = (a > 0.0) or (b > 0.0) or (c > 0.0) or (d > 0.0)
  let hasNeg = (a < 0.0) or (b < 0.0) or (c < 0.0) or (d < 0.0)
  hasPos and hasNeg

proc computeStats*(g: FhnGrid): SpiralStats =
  var st: SpiralStats
  st.minU = g.u0[0]
  st.maxU = g.u0[0]
  var sumU2 = 0.0
  var sumV2 = 0.0
  var excited = 0'u32

  for i in 0 ..< GridCells:
    let u = g.u0[i]
    let v = g.v0[i]
    if u < st.minU: st.minU = u
    if u > st.maxU: st.maxU = u
    if u > 0.2: inc excited
    sumU2 += u * u
    sumV2 += v * v

  var tips = 0'u32
  for y in 0 ..< (GridN - 1):
    for x in 0 ..< (GridN - 1):
      let i00 = idx(x, y)
      let i10 = idx(x + 1, y)
      let i01 = idx(x, y + 1)
      let i11 = idx(x + 1, y + 1)
      # Phase singularity where u = 0 and v = v* (or v = 0) contours intersect
      if hasSignChange(g.u0[i00], g.u0[i10], g.u0[i01], g.u0[i11]) and
         hasSignChange(g.v0[i00], g.v0[i10], g.v0[i01], g.v0[i11]):
        inc tips

  st.tipsDetected = tips
  st.excitedCells = excited
  st.l2U = sumU2 / float64(GridCells)
  st.l2V = sumV2 / float64(GridCells)
  st
