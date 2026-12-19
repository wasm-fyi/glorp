{.push checks: off.}

import math_det
import chebyshev

proc glorp_heap_reset() {.importc.}

var gWs: ChebWorkspace

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # Case 1: High-frequency Chebyshev smoothing filter (no inner products)
  initAnisotropicGrid(gWs.grid, anisoRatio = 1.6, reaction = 12.0)
  estimateGershgorinBounds(gWs.grid)

  # High-frequency checkerboard + multi-mode initial error e_0 = x_0 - x_true (with b = 0 -> x_true = 0)
  for j in 0 ..< GridN:
    for i in 0 ..< GridN:
      let idx = j * GridN + i
      gWs.b[idx] = 0.0
      let hf = if ((i + j) and 1) == 0: 1.0 else: -1.0
      let mid = if ((i xor j) and 2) == 0: 0.5 else: -0.5
      gWs.x[idx] = hf + 0.35 * mid

  var err0 = 0.0
  for i in 0 ..< TotalN: err0 += gWs.x[i] * gWs.x[i]
  err0 = sqrtDet(err0)

  # Smooth upper spectrum [0.22 * lambdaMax, 1.02 * lambdaMax]
  chebyshevSmooth(gWs.grid, gWs.b, gWs.x, gWs.r, gWs.d, 0.22 * gWs.grid.lambdaMax, 1.02 * gWs.grid.lambdaMax, degree = 10)

  var err1 = 0.0
  for i in 0 ..< TotalN: err1 += gWs.x[i] * gWs.x[i]
  err1 = sqrtDet(err1)
  if err1 >= 0.25 * err0:
    return 0xDEAD0001'u64

  digest = fnvMixF64(digest, gWs.grid.lambdaMax)
  digest = fnvMixF64(digest, err1 / err0)
  for i in countup(0, TotalN - 1, 16):
    digest = fnvMixF64(digest, gWs.x[i])

  # Case 2: Chebyshev-preconditioned CG (degree-6 polynomial preconditioner)
  var rng = 0x517cc1b727220a95'u64
  for i in 0 ..< TotalN:
    let r = float64(splitmix64(rng) and 0xffff'u64) / 65535.0
    gWs.xTrue[i] = 0.4 + 1.2 * r
  applyMatrixFree(gWs.grid, gWs.xTrue, gWs.b)

  let res = chebyshevPcg(gWs, polyDeg = 6, maxOuter = 120, tol = 1e-10)
  if res.relRes > 1e-9:
    return 0xDEAD0002'u64 or uint64(res.iters)

  var solErr2 = 0.0
  for i in 0 ..< TotalN:
    let diff = gWs.x[i] - gWs.xTrue[i]
    solErr2 += diff * diff
  if sqrtDet(solErr2) > 1e-7:
    return 0xDEAD0003'u64

  digest = fnvMixU64(digest, uint64(res.iters))
  for i in countup(0, TotalN - 1, 12):
    digest = fnvMixF64(digest, gWs.x[i])

  digest
