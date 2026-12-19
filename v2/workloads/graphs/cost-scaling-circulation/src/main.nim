import netgen
import cost_scaling

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc hashResult(h_in: uint64, res: CirculationResult): uint64 =
  var h = fnv1a64(h_in, cast[uint64](res.totalCost))
  h = fnv1a64(h, uint64(res.phases))
  for f in res.arcFlows:
    h = fnv1a64(h, cast[uint64](f))
  for p in res.potentials:
    h = fnv1a64(h, cast[uint64](p))
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # 1. Known-answer 6-node pure circulation: exact optimal cost = -28
  let p1 = genKnownCirculation6()
  let r1 = solveCostScaling(p1)
  if not r1.feasible or not r1.optimal or r1.totalCost != -28:
    return 0xDEAD0001'u64
  h = hashResult(h, r1)

  # 2. 8x8 directed torus transshipment (N=64)
  let p2 = genGridTransshipment(8, 8, 0x1122334455667788'u64)
  let r2 = solveCostScaling(p2)
  if not r2.feasible or not r2.optimal:
    return 0xDEAD0002'u64
  h = hashResult(h, r2)

  # 3. Bipartite 48x48 transportation + feedback cycles (N=96)
  let p3 = genBipartiteTransport(48, 0xCAFEBABEDEADBEEF'u64)
  let r3 = solveCostScaling(p3)
  if not r3.feasible or not r3.optimal:
    return 0xDEAD0003'u64
  h = hashResult(h, r3)

  # 4. 120-node negative-cycle arbitrage circulation
  let p4 = genArbitrageCirculation(120, 0x0F1E2D3C4B5A6978'u64)
  let r4 = solveCostScaling(p4)
  if not r4.feasible or not r4.optimal or r4.totalCost >= 0:
    return 0xDEAD0004'u64
  h = hashResult(h, r4)

  h
