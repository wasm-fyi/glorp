{.push checks: off.}

import math_det
import csr
import sell_c_sigma

proc glorp_heap_reset() {.importc.}

var gWs: SpMvWorkspace

proc initVec(x: var openArray[float64], n: int, seed: uint64) =
  var rng = seed
  for i in 0 ..< n:
    x[i] = -1.0 + 2.0 * (float64(splitmix64(rng) mod 2001'u64) / 2000.0)

proc runSellConfig(n, c, sigma, chainSteps: int, seed: uint64, digest: var uint64): bool =
  buildSellCSigma(gWs.mat, gWs.sell, c, sigma, gWs.rowLens)
  # Sorting with sigma > C must strictly reduce padding compared to un-sorted ELLPACK
  if gWs.sell.totalStored >= gWs.sell.ellpackStored:
    return false

  initVec(gWs.x, n, seed)
  csrSpmv(gWs.mat, gWs.x, gWs.yCsr)
  sellCSpmv(gWs.sell, gWs.x, gWs.ySell)

  var maxDiff = 0.0
  for i in 0 ..< n:
    let d = absDet(gWs.ySell[i] - gWs.yCsr[i])
    if d > maxDiff: maxDiff = d
  if maxDiff > 1e-12:
    return false

  # Multi-step normalized SpMV iteration chain using SELL-C-sigma
  for step in 0 ..< chainSteps:
    sellCSpmv(gWs.sell, gWs.x, gWs.ySell)
    var normSq = 0.0
    for i in 0 ..< n:
      normSq += gWs.ySell[i] * gWs.ySell[i]
    let invNorm = 1.0 / (sqrtDet(normSq) + 1e-30)
    for i in 0 ..< n:
      gWs.x[i] = gWs.ySell[i] * invNorm

  # Final verification against CSR on evolved vector
  csrSpmv(gWs.mat, gWs.x, gWs.yCsr)
  sellCSpmv(gWs.sell, gWs.x, gWs.ySell)
  for i in 0 ..< n:
    if absDet(gWs.ySell[i] - gWs.yCsr[i]) > 1e-12:
      return false

  digest = fnvMixU64(digest, uint64(gWs.sell.totalStored))
  for i in countup(0, n - 1, 8):
    digest = fnvMixF64(digest, gWs.ySell[i])
  true

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # Case 1: Irregular power-law sparse graph (N = 768) under SELL-4-32 and SELL-8-64
  buildIrregularPowerLaw(gWs.mat, 768, 0x1122334455667788'u64)
  if not runSellConfig(768, 4, 32, 12, 0xaaaa1111'u64, digest):
    return 0xDEAD0001'u64
  if not runSellConfig(768, 8, 64, 16, 0xbbbb2222'u64, digest):
    return 0xDEAD0002'u64

  # Case 2: Irregular FEM + multipoint constraint matrix (N = 1024) under SELL-8-64 and SELL-16-128
  buildIrregularFem(gWs.mat, 1024, 0x9988776655443322'u64)
  if not runSellConfig(1024, 8, 64, 16, 0xcccc3333'u64, digest):
    return 0xDEAD0003'u64
  if not runSellConfig(1024, 16, 128, 12, 0xdddd4444'u64, digest):
    return 0xDEAD0004'u64

  digest
