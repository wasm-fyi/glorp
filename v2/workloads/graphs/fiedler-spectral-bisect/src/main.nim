import lanczos_fiedler

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc quantizeF64(x, scale: float64): uint64 {.inline.} =
  let s = x * scale
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc genBarbell32(): seq[WeightedEdge] =
  result = @[]
  for c in 0 ..< 2:
    let base = c * 16
    for i in 0 ..< 16:
      for j in i + 1 ..< 16:
        result.add(WeightedEdge(u: int32(base + i), v: int32(base + j), w: 2.5))
  # Thin bottleneck bridge between cluster 0 and cluster 1
  result.add(WeightedEdge(u: 0, v: 16, w: 0.4))
  result.add(WeightedEdge(u: 5, v: 21, w: 0.3))

proc genWeightedMesh(rows, cols: int, seedIn: uint64): seq[WeightedEdge] =
  var rng = seedIn
  result = @[]
  for r in 0 ..< rows:
    for c in 0 ..< cols:
      let u = r * cols + c
      if c + 1 < cols:
        let w = 1.0 + float64(splitmix64(rng) mod 20'u64) * 0.1
        result.add(WeightedEdge(u: int32(u), v: int32(u + 1), w: w))
      if r + 1 < rows:
        let w = 1.0 + float64(splitmix64(rng) mod 20'u64) * 0.1
        result.add(WeightedEdge(u: int32(u), v: int32(u + cols), w: w))

proc genAsymmetricSbm(n1, n2: int, seedIn: uint64): seq[WeightedEdge] =
  var rng = seedIn
  let n = n1 + n2
  result = @[]
  # Intra-block backbone + dense edges
  for i in 0 ..< n1:
    result.add(WeightedEdge(u: int32(i), v: int32((i + 1) mod n1), w: 3.0))
    for _ in 0 ..< 4:
      let j = int(splitmix64(rng) mod uint64(n1))
      if i != j:
        result.add(WeightedEdge(u: int32(i), v: int32(j), w: 1.5 + float64(splitmix64(rng) mod 15'u64) * 0.2))
  for i in 0 ..< n2:
    let u = n1 + i
    let v = n1 + ((i + 1) mod n2)
    result.add(WeightedEdge(u: int32(u), v: int32(v), w: 3.0))
    for _ in 0 ..< 4:
      let j = n1 + int(splitmix64(rng) mod uint64(n2))
      if u != j:
        result.add(WeightedEdge(u: int32(u), v: int32(j), w: 1.5 + float64(splitmix64(rng) mod 15'u64) * 0.2))
  # Sparse weak inter-block edges
  for _ in 0 ..< 6:
    let u = int(splitmix64(rng) mod uint64(n1))
    let v = n1 + int(splitmix64(rng) mod uint64(n2))
    result.add(WeightedEdge(u: int32(u), v: int32(v), w: 0.25))
  discard n

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # 1. Known-answer 32-vertex barbell: must split into exact 16/16 clusters with 2 cut edges
  let e1 = genBarbell32()
  let lap1 = buildLaplacianCSR(32, e1)
  let r1 = lanczosFiedlerBisect(lap1, 32)
  if r1.residualNorm > 1e-6 or r1.cutEdges != 2 or r1.leftSize != 16:
    return 0xDEAD0001'u64
  for i in 0 ..< 32:
    if r1.side[i] != r1.side[0] and i < 16:
      return 0xDEAD0002'u64
  h = fnv1a64(h, quantizeF64(r1.lambda2, 1.0e8))
  h = fnv1a64(h, quantizeF64(r1.bestNcut, 1.0e8))

  # 2. Weighted 8x16 mesh grid (N=128): spectral bisection across narrow dimension
  let e2 = genWeightedMesh(8, 16, 0x123456789ABCDEF0'u64)
  let lap2 = buildLaplacianCSR(128, e2)
  let r2 = lanczosFiedlerBisect(lap2, 56)
  if r2.residualNorm > 1e-4 or r2.bestNcut > 0.25:
    return 0xDEAD0003'u64
  h = fnv1a64(h, uint64(r2.leftSize))
  h = fnv1a64(h, uint64(r2.cutEdges))
  h = fnv1a64(h, quantizeF64(r2.lambda2, 1.0e8))
  h = fnv1a64(h, quantizeF64(r2.bestNcut, 1.0e8))
  h = fnv1a64(h, quantizeF64(r2.medianNcut, 1.0e8))
  for i in 0 ..< 128:
    h = fnv1a64(h, uint64(r2.side[i]))

  # 3. Asymmetric Stochastic Block Model (64 + 96 = 160 nodes): sweep cut finds true 64/96 split
  let e3 = genAsymmetricSbm(64, 96, 0xCAFEBABEDEADBEEF'u64)
  let lap3 = buildLaplacianCSR(160, e3)
  let r3 = lanczosFiedlerBisect(lap3, 56)
  if r3.residualNorm > 1e-4 or r3.bestNcut > r3.medianNcut + 1e-9:
    return 0xDEAD0004'u64
  h = fnv1a64(h, uint64(r3.leftSize))
  h = fnv1a64(h, uint64(r3.cutEdges))
  h = fnv1a64(h, quantizeF64(r3.lambda2, 1.0e8))
  h = fnv1a64(h, quantizeF64(r3.bestConductance, 1.0e8))
  for i in 0 ..< 160:
    h = fnv1a64(h, quantizeF64(r3.fiedler[i], 1.0e5))

  h
