{.push checks: off.}

import mathdet
import laplacian
import matrix_det

proc glorp_heap_reset() {.importc.}

var gLap: LaplacianMatrix
var gWs: DetWorkspace

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # 1. Exact Petersen graph verification (exact spanning trees = 2000)
  buildPetersenGraph(gLap)
  let pet1 = detModPrime(gLap, 0, Prime1, gWs)
  let pet2 = detModPrime(gLap, 5, Prime2, gWs)
  if pet1 != 2000'u64 or pet2 != 2000'u64:
    return 0xDEAD0001'u64
  digest = fnvMixU64(digest, pet1)

  # 2. Cayley's formula verification on K_32: tau(K_32) = 32^30 mod P
  buildCompleteGraph(gLap, 32)
  let cayley1 = detModPrime(gLap, 0, Prime1, gWs)
  let cayley2 = detModPrime(gLap, 17, Prime2, gWs)
  if cayley1 != modPow(32'u64, 30'u64, Prime1) or cayley2 != modPow(32'u64, 30'u64, Prime2):
    return 0xDEAD0002'u64
  digest = fnvMixU64(digest, cayley1)
  digest = fnvMixU64(digest, cayley2)
  digest = fnvMixF64(digest, logDetF64(gLap, 0, gWs))

  # 3. 8x8 Grid graph (64 nodes) with cofactor invariance check
  buildGridGraph(gLap, 8, 8)
  let gridA = detModPrime(gLap, 0, Prime1, gWs)
  let gridB = detModPrime(gLap, 35, Prime1, gWs)
  let gridP2 = detModPrime(gLap, 0, Prime2, gWs)
  if gridA == 0'u64 or gridA != gridB:
    return 0xDEAD0003'u64
  digest = fnvMixU64(digest, gridA)
  digest = fnvMixU64(digest, gridP2)
  digest = fnvMixF64(digest, logDetF64(gLap, 0, gWs))

  # 4. 96-node weighted random multigraph (cofactor invariance + dual prime + logDet)
  buildRandomMultigraph(gLap, 96, 380, 5, 0x1F2E3D4C5A6B7C8D'u64)
  let randA = detModPrime(gLap, 0, Prime1, gWs)
  let randB = detModPrime(gLap, 48, Prime1, gWs)
  let randP2 = detModPrime(gLap, 0, Prime2, gWs)
  if randA == 0'u64 or randA != randB:
    return 0xDEAD0004'u64
  digest = fnvMixU64(digest, randA)
  digest = fnvMixU64(digest, randP2)
  digest = fnvMixF64(digest, logDetF64(gLap, 0, gWs))

  # 5. 80-node barbell bridge graph
  buildBarbellPlusBridges(gLap, 80, 0x9E3779B97F4A7C15'u64)
  let barbA = detModPrime(gLap, 0, Prime1, gWs)
  let barbB = detModPrime(gLap, 61, Prime1, gWs)
  let barbP2 = detModPrime(gLap, 0, Prime2, gWs)
  if barbA == 0'u64 or barbA != barbB:
    return 0xDEAD0005'u64
  digest = fnvMixU64(digest, barbA)
  digest = fnvMixU64(digest, barbP2)
  digest = fnvMixF64(digest, logDetF64(gLap, 0, gWs))

  digest
