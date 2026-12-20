{.push checks: off.}

import bipartite

proc glorp_heap_reset() {.importc.}

proc splitmix64(x_in: uint64): uint64 {.inline.} =
  var z = x_in + 0x9e3779b97f4a7c15'u64
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnv1a64(h_in, v_in: uint64): uint64 {.inline.} =
  var h = h_in
  var v = v_in
  for _ in 0 ..< 8:
    h = (h xor (v and 0xFF'u64)) * 1099511628211'u64
    v = v shr 8
  h

proc makeBipartiteGridAndChords(nSide: int32, seed: uint64): Graph =
  let n = nSide * 2
  var eu: seq[int32] = @[]
  var ev: seq[int32] = @[]
  var rng = seed
  # Even vertices 0..nSide-1 on left, nSide..2*nSide-1 on right (strictly bipartite)
  for i in 0'i32 ..< nSide:
    eu.add(i)
    ev.add(nSide + i)
    eu.add(i)
    ev.add(nSide + ((i + 1) mod nSide))
    for _ in 0 ..< 2:
      rng = splitmix64(rng)
      let j = int32(rng mod uint64(nSide))
      if j != i and j != ((i + 1) mod nSide):
        eu.add(i)
        ev.add(nSide + j)
  buildCsr(n, eu, ev)

proc makeOddCyclePlanted(n: int32, cycleLen: int32, seed: uint64): Graph =
  var eu: seq[int32] = @[]
  var ev: seq[int32] = @[]
  var rng = seed
  # Bipartite backbone (even-odd)
  for i in 0'i32 ..< n - 1:
    eu.add(i)
    ev.add(i + 1)
  # Random bipartite cross-edges
  for _ in 0 ..< n * 2:
    rng = splitmix64(rng)
    let a = int32(rng mod uint64(n))
    rng = splitmix64(rng)
    var b = int32(rng mod uint64(n))
    if (a and 1) == (b and 1):
      b = (b + 1) mod n
    if a != b:
      eu.add(a)
      ev.add(b)
  # Plant explicit odd chord creating an odd cycle
  let anchor = 10'i32
  eu.add(anchor)
  ev.add(anchor + cycleLen - 1)
  buildCsr(n, eu, ev)

proc makeRandomExpander(n: int32, extraEdges: int32, seed: uint64): Graph =
  var eu: seq[int32] = @[]
  var ev: seq[int32] = @[]
  var rng = seed
  for i in 0'i32 ..< n:
    eu.add(i)
    ev.add((i + 1) mod n)
  for _ in 0 ..< extraEdges:
    rng = splitmix64(rng)
    let a = int32(rng mod uint64(n))
    rng = splitmix64(rng)
    let b = int32(rng mod uint64(n))
    if a != b:
      eu.add(a)
      ev.add(b)
  buildCsr(n, eu, ev)

proc makeDisconnectedMixed(seed: uint64): Graph =
  # Component 0: bipartite C_64 + chords (nodes 0..63)
  # Component 1: non-bipartite 65-node odd ring + chords (nodes 64..128)
  var eu: seq[int32] = @[]
  var ev: seq[int32] = @[]
  var rng = seed
  for i in 0'i32 ..< 64'i32:
    eu.add(i)
    ev.add((i + 1) mod 64)
  for _ in 0 ..< 48:
    rng = splitmix64(rng)
    let a = int32(rng mod 32'u64) * 2
    rng = splitmix64(rng)
    let b = int32(rng mod 32'u64) * 2 + 1
    eu.add(a)
    ev.add(b)
  for i in 0'i32 ..< 65'i32:
    eu.add(64 + i)
    ev.add(64 + ((i + 1) mod 65))
  for _ in 0 ..< 60:
    rng = splitmix64(rng)
    let a = 64 + int32(rng mod 65'u64)
    rng = splitmix64(rng)
    let b = 64 + int32(rng mod 65'u64)
    if a != b:
      eu.add(a)
      ev.add(b)
  buildCsr(129, eu, ev)

proc verifyOddCycle(g: Graph, cycle: openArray[int32]): bool =
  if cycle.len < 3 or (cycle.len and 1) == 0:
    return false
  for i in 0 ..< cycle.len:
    let u = cycle[i]
    let v = cycle[(i + 1) mod cycle.len]
    if not hasEdge(g, u, v):
      return false
  true

proc runSuite(): uint64 =
  var acc = 14695981039346656037'u64

  let graphs = [
    makeBipartiteGridAndChords(64, 0x4249504152543131'u64),
    makeOddCyclePlanted(128, 7, 0x4249504152543232'u64),
    makeRandomExpander(160, 280, 0x4249504152543333'u64),
    makeDisconnectedMixed(0x4249504152543434'u64)
  ]

  for idx, g in graphs:
    let res = checkBipartiteAndMaxCut(g)
    if idx == 0:
      if not res.isBipartite or int32(res.cutEdges) != g.m:
        return 0xDEAD0001'u64
    else:
      if res.isBipartite or not verifyOddCycle(g, res.oddCycle):
        return 0xDEAD0002'u64 or uint64(idx)
      if int32(res.cutEdges) * 2 < g.m:
        return 0xDEAD0003'u64 or uint64(idx)

    acc = fnv1a64(acc, if res.isBipartite: 1'u64 else: 0'u64)
    acc = fnv1a64(acc, uint64(res.oddCycle.len))
    for v in res.oddCycle:
      acc = fnv1a64(acc, uint64(v))
    acc = fnv1a64(acc, uint64(res.cutEdges))
    acc = fnv1a64(acc, uint64(res.swapCount))
    acc = fnv1a64(acc, uint64(simd_hash_partition(unsafeAddr res.side[0], g.n)))

  acc

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  runSuite()
