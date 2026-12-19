import std/math

type
  ShapeKind* = enum
    skZalesakSlot
    skStarPetal
    skTwinEllipses

  LevelSetGrid* = object
    nx*, ny*: int
    pad*: int
    stride*: int
    dx*: float64
    phi*: seq[float64]

proc initGrid*(nx, ny: int, domainWidth: float64): LevelSetGrid =
  const pad = 3
  let stride = nx + 2 * pad
  let rows = ny + 2 * pad
  result = LevelSetGrid(
    nx: nx,
    ny: ny,
    pad: pad,
    stride: stride,
    dx: domainWidth / float64(nx),
    phi: newSeq[float64](stride * rows),
  )

proc extrapolateGhosts*(g: var LevelSetGrid) =
  let pad = g.pad
  let nx = g.nx
  let ny = g.ny
  let st = g.stride

  # Linear extrapolation in x
  for iy in 0 ..< ny:
    let py = iy + pad
    let base = py * st
    for p in 1 .. pad:
      g.phi[base + pad - p] = 2.0 * g.phi[base + pad - p + 1] - g.phi[base + pad - p + 2]
      g.phi[base + pad + nx - 1 + p] = 2.0 * g.phi[base + pad + nx - 2 + p] - g.phi[base + pad + nx - 3 + p]

  # Linear extrapolation in y (including corner ghosts)
  for px in 0 ..< st:
    for p in 1 .. pad:
      g.phi[(pad - p) * st + px] = 2.0 * g.phi[(pad - p + 1) * st + px] - g.phi[(pad - p + 2) * st + px]
      g.phi[(pad + ny - 1 + p) * st + px] = 2.0 * g.phi[(pad + ny - 2 + p) * st + px] - g.phi[(pad + ny - 3 + p) * st + px]

proc zalesakExact(x, y: float64): float64 =
  let r = sqrt(x * x + y * y) - 0.34
  let slotX = abs(x) - 0.075
  let slotY = 0.06 - y
  let inSlot = max(slotX, slotY)
  # Smooth union/difference approximation
  max(r, -inSlot)

proc starPetalExact(x, y: float64): float64 =
  let r = sqrt(x * x + y * y)
  let ang = arctan2(y, x)
  let targetR = 0.30 + 0.095 * cos(5.0 * ang) + 0.03 * sin(3.0 * ang)
  r - targetR

proc twinEllipsesExact(x, y: float64): float64 =
  let d1 = sqrt(((x + 0.16) / 0.22) * ((x + 0.16) / 0.22) + ((y - 0.04) / 0.14) * ((y - 0.04) / 0.14)) - 1.0
  let d2 = sqrt(((x - 0.17) / 0.19) * ((x - 0.17) / 0.19) + ((y + 0.05) / 0.17) * ((y + 0.05) / 0.17)) - 1.0
  min(d1 * 0.16, d2 * 0.16)

proc buildDistortedField*(nx, ny: int, kind: ShapeKind): LevelSetGrid =
  result = initGrid(nx, ny, 1.0)
  let pad = result.pad
  let st = result.stride
  for iy in 0 ..< ny:
    let y = -0.5 + (float64(iy) + 0.5) * result.dx
    for ix in 0 ..< nx:
      let x = -0.5 + (float64(ix) + 0.5) * result.dx
      let d0 = case kind
        of skZalesakSlot: zalesakExact(x, y)
        of skStarPetal: starPetalExact(x, y)
        of skTwinEllipses: twinEllipsesExact(x, y)
      # Apply steep/flat nonlinear gradient distortion while preserving the zero contour
      let warp = 0.35 + 2.4 * (x * x + y * y) + 0.45 * sin(5.0 * x) * cos(5.0 * y)
      result.phi[(iy + pad) * st + (ix + pad)] = d0 * warp
  extrapolateGhosts(result)
