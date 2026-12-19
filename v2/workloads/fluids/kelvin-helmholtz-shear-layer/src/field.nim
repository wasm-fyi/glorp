{.push checks: off.}

const
  N* = 64
  MASK* = N - 1
  CELLS* = N * N
  DX* = 1.0'f32 / float32(N)
  INV_DX* = float32(N)
  PI_F* = 3.14159265358979323846'f32

type
  ShearGrid* = object
    u*: array[CELLS, float32]
    v*: array[CELLS, float32]
    uStar*: array[CELLS, float32]
    vStar*: array[CELLS, float32]
    p*: array[CELLS, float32]
    rhs*: array[CELLS, float32]
    tracer*: array[CELLS, float32]
    tracerNext*: array[CELLS, float32]
    vort*: array[CELLS, float32]
    nu*: float32
    riNumber*: float32
    dt*: float32

  ShearDiagnostics* = object
    enstrophy*: float32
    kineticEnergy*: float32
    tracerVariance*: float32
    maxVorticity*: float32

proc sinf*(x: float32): float32 {.importc: "sinf", header: "<math.h>".}
proc cosf*(x: float32): float32 {.importc: "cosf", header: "<math.h>".}
proc expf*(x: float32): float32 {.importc: "expf", header: "<math.h>".}
proc fabsf*(x: float32): float32 {.importc: "fabsf", header: "<math.h>".}
proc glorpHeapReset*() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}
proc xxh64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc: "XXH64", header: "xxhash.h".}

proc clampF*(x, lo, hi: float32): float32 {.inline.} =
  if x < lo: lo elif x > hi: hi else: x

proc tanhfApprox(x: float32): float32 {.inline.} =
  let xc = clampF(x, -10.0'f32, 10.0'f32)
  let e2 = expf(2.0'f32 * xc)
  (e2 - 1.0'f32) / (e2 + 1.0'f32)

proc initShearLayer*(g: var ShearGrid, riNumber: float32, shearModes: int32) =
  g.nu = 1.8e-4'f32
  g.riNumber = riNumber
  g.dt = 0.008'f32

  let delta = 0.042'f32
  let kMode = float32(shearModes)

  for j in 0 ..< N:
    let y = (float32(j) + 0.5'f32) * DX
    # Counter-flowing double shear layer (Minion & Brown 1997)
    let uShear = if y <= 0.5'f32:
      tanhfApprox((y - 0.25'f32) / delta)
    else:
      tanhfApprox((0.75'f32 - y) / delta)

    # Stratified scalar density tracer (1 inside middle jet, 0 outside)
    let tVal = if y <= 0.5'f32:
      0.5'f32 * (1.0'f32 + tanhfApprox((y - 0.25'f32) / delta))
    else:
      0.5'f32 * (1.0'f32 + tanhfApprox((0.75'f32 - y) / delta))

    for i in 0 ..< N:
      let x = (float32(i) + 0.5'f32) * DX
      let idx = j * N + i
      let pert = 0.085'f32 * sinf(2.0'f32 * PI_F * kMode * x) +
                 0.025'f32 * cosf(2.0'f32 * PI_F * (kMode + 1.0'f32) * x)

      g.u[idx] = uShear
      g.v[idx] = pert
      g.uStar[idx] = uShear
      g.vStar[idx] = pert
      g.p[idx] = 0.0'f32
      g.rhs[idx] = 0.0'f32
      g.tracer[idx] = tVal
      g.tracerNext[idx] = tVal
      g.vort[idx] = 0.0'f32

proc computeShearDiagnostics*(g: var ShearGrid): ShearDiagnostics =
  let inv2dx = 0.5'f32 * INV_DX
  var ens = 0.0'f32
  var ke = 0.0'f32
  var tSum = 0.0'f32
  var t2Sum = 0.0'f32
  var maxW = 0.0'f32

  for j in 0 ..< N:
    let jm = (j - 1) and MASK
    let jp = (j + 1) and MASK
    let row = j * N
    let rowM = jm * N
    let rowP = jp * N
    for i in 0 ..< N:
      let im = (i - 1) and MASK
      let ip = (i + 1) and MASK
      let idx = row + i

      let dvdx = (g.v[row + ip] - g.v[row + im]) * inv2dx
      let dudy = (g.u[rowP + i] - g.u[rowM + i]) * inv2dx
      let w = dvdx - dudy
      g.vort[idx] = w
      let aw = fabsf(w)
      if aw > maxW: maxW = aw

      ens += w * w
      ke += 0.5'f32 * (g.u[idx] * g.u[idx] + g.v[idx] * g.v[idx])
      let tr = g.tracer[idx]
      tSum += tr
      t2Sum += tr * tr

  let invCells = 1.0'f32 / float32(CELLS)
  let meanT = tSum * invCells
  ShearDiagnostics(
    enstrophy: ens * DX * DX,
    kineticEnergy: ke * DX * DX,
    tracerVariance: max(0.0'f32, t2Sum * invCells - meanT * meanT),
    maxVorticity: maxW,
  )
