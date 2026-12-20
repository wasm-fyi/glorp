{.push checks: off.}

const
  GridN* = 64
  GridCells* = GridN * GridN

type
  FhnParams* = object
    du*: float64
    dv*: float64
    a*: float64
    b*: float64
    eps*: float64
    dx*: float64
    dt*: float64

  FhnGrid* = object
    u0*: array[GridCells, float64]
    u1*: array[GridCells, float64]
    v0*: array[GridCells, float64]
    v1*: array[GridCells, float64]
    ku*: array[GridCells, float64]
    kv*: array[GridCells, float64]
    uStar*: float64
    vStar*: float64

proc idx*(x, y: int): int {.inline.} =
  y * GridN + x

proc clampCoord(c: int): int {.inline.} =
  if c < 0: 0
  elif c >= GridN: GridN - 1
  else: c

proc solveEquilibrium*(a, b: float64; uOut, vOut: var float64) =
  # Solve f(u) = u - u^3/3 - (u + a)/b = 0 via Newton-Raphson
  var u = -1.2
  for _ in 0 ..< 24:
    let f = u - (u * u * u) / 3.0 - (u + a) / b
    let df = 1.0 - u * u - 1.0 / b
    let step = f / df
    u -= step
    if step * step < 1e-26:
      break
  uOut = u
  vOut = (u + a) / b

proc initGrid*(g: var FhnGrid; p: FhnParams) =
  solveEquilibrium(p.a, p.b, g.uStar, g.vStar)
  for i in 0 ..< GridCells:
    g.u0[i] = g.uStar
    g.u1[i] = g.uStar
    g.v0[i] = g.vStar
    g.v1[i] = g.vStar
    g.ku[i] = 0.0
    g.kv[i] = 0.0

proc laplacian9*(field: array[GridCells, float64]; x, y: int; inv6Dx2: float64): float64 {.inline.} =
  # Isotropic 9-point Mehrstellen stencil with zero-flux Neumann boundaries
  let xm = clampCoord(x - 1)
  let xp = clampCoord(x + 1)
  let ym = clampCoord(y - 1)
  let yp = clampCoord(y + 1)

  let c  = field[idx(x, y)]
  let ortho = field[idx(xm, y)] + field[idx(xp, y)] + field[idx(x, ym)] + field[idx(x, yp)]
  let diag  = field[idx(xm, ym)] + field[idx(xp, ym)] + field[idx(xm, yp)] + field[idx(xp, yp)]
  (4.0 * ortho + diag - 20.0 * c) * inv6Dx2

proc exciteRect*(g: var FhnGrid; x0, y0, x1, y1: int; uVal, vVal: float64) =
  let loX = max(0, x0)
  let hiX = min(GridN, x1)
  let loY = max(0, y0)
  let hiY = min(GridN, y1)
  for y in loY ..< hiY:
    for x in loX ..< hiX:
      let k = idx(x, y)
      g.u0[k] = uVal
      g.v0[k] = vVal
