type
  FlowArcInput* = object
    u*, v*: int32
    cap*: int64
    cost*: int64

  CirculationProblem* = object
    n*: int
    supply*: seq[int64]
    arcs*: seq[FlowArcInput]

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

# 1. Known-answer 6-node pure circulation (zero supply) with two disjoint profitable cycles (opt = -28)
proc genKnownCirculation6*(): CirculationProblem =
  let supply = newSeq[int64](6)
  let arcs = @[
    FlowArcInput(u: 0, v: 1, cap: 5, cost: -3),
    FlowArcInput(u: 1, v: 2, cap: 4, cost: -2),
    FlowArcInput(u: 2, v: 0, cap: 6, cost: 1),   # cycle 0-1-2-0: cost -4, max flow 4 -> -16
    FlowArcInput(u: 3, v: 4, cap: 7, cost: -4),
    FlowArcInput(u: 4, v: 5, cap: 3, cost: 1),
    FlowArcInput(u: 5, v: 3, cap: 5, cost: -1),  # cycle 3-4-5-3: cost -4, max flow 3 -> -12
    FlowArcInput(u: 2, v: 3, cap: 4, cost: 5),   # costly cross bridges -> unused in optimum
    FlowArcInput(u: 5, v: 0, cap: 4, cost: 5),
  ]
  CirculationProblem(n: 6, supply: supply, arcs: arcs)

# 2. Directed 8x8 torus transshipment network with mixed positive/negative costs
proc genGridTransshipment*(rows, cols: int, seedIn: uint64): CirculationProblem =
  var rng = seedIn
  let n = rows * cols
  var supply = newSeq[int64](n)
  var arcs: seq[FlowArcInput] = @[]

  for r in 0 ..< rows:
    for c in 0 ..< cols:
      let u = r * cols + c
      let right = r * cols + ((c + 1) mod cols)
      let down = ((r + 1) mod rows) * cols + c
      let cap1 = int64(15 + (splitmix64(rng) mod 35'u64))
      let cost1 = int64(splitmix64(rng) mod 25'u64) - 4
      arcs.add(FlowArcInput(u: int32(u), v: int32(right), cap: cap1, cost: cost1))

      let cap2 = int64(15 + (splitmix64(rng) mod 35'u64))
      let cost2 = int64(splitmix64(rng) mod 25'u64) - 4
      arcs.add(FlowArcInput(u: int32(u), v: int32(down), cap: cap2, cost: cost2))

      if ((r + c) and 1) == 0:
        let diag = ((r + 1) mod rows) * cols + ((c + 1) mod cols)
        let cap3 = int64(8 + (splitmix64(rng) mod 20'u64))
        let cost3 = int64(splitmix64(rng) mod 30'u64) + 2
        arcs.add(FlowArcInput(u: int32(u), v: int32(diag), cap: cap3, cost: cost3))

  # Create balanced supplies by routing deterministic flow packets along random arcs
  for i in 0 ..< n:
    let amt = int64(3 + (splitmix64(rng) mod 9'u64))
    let src = i
    let dst = (i + cols + 3) mod n
    supply[src] += amt
    supply[dst] -= amt

  CirculationProblem(n: n, supply: supply, arcs: arcs)

# 3. Bipartite min-cost assignment/transportation network (48 producers -> 48 consumers)
proc genBipartiteTransport*(k: int, seedIn: uint64): CirculationProblem =
  var rng = seedIn
  let n = k * 2
  var supply = newSeq[int64](n)
  var arcs: seq[FlowArcInput] = @[]

  for i in 0 ..< k:
    let amt = int64(10 + (splitmix64(rng) mod 20'u64))
    supply[i] += amt
    let partner = k + ((i + 7) mod k)
    supply[partner] -= amt
    # Guaranteed feasible arc + 7 random candidates per producer
    arcs.add(FlowArcInput(u: int32(i), v: int32(partner), cap: amt + 20, cost: int64(10 + (splitmix64(rng) mod 40'u64))))
    for _ in 0 ..< 7:
      let j = k + int(splitmix64(rng) mod uint64(k))
      let c = int64(2 + (splitmix64(rng) mod 50'u64))
      let cap = int64(12 + (splitmix64(rng) mod 30'u64))
      arcs.add(FlowArcInput(u: int32(i), v: int32(j), cap: cap, cost: c))

  # Add return feedback arcs from consumers to producers for circulation cycles
  for j in 0 ..< k:
    let u = k + j
    let v = (j + 3) mod k
    arcs.add(FlowArcInput(u: int32(u), v: int32(v), cap: 18, cost: int64(splitmix64(rng) mod 30'u64) - 8))

  CirculationProblem(n: n, supply: supply, arcs: arcs)

# 4. Pure negative-cycle arbitrage circulation network (N=120)
proc genArbitrageCirculation*(n: int, seedIn: uint64): CirculationProblem =
  var rng = seedIn
  let supply = newSeq[int64](n)
  var arcs: seq[FlowArcInput] = @[]

  for u in 0 ..< n:
    # Backbone ring + 5 random chords with mixed positive and negative costs
    let nxt = (u + 1) mod n
    let cRing = int64(splitmix64(rng) mod 17'u64) - 6
    arcs.add(FlowArcInput(u: int32(u), v: int32(nxt), cap: int64(12 + (splitmix64(rng) mod 25'u64)), cost: cRing))
    for _ in 0 ..< 5:
      let v = int(splitmix64(rng) mod uint64(n))
      if v != u:
        let cost = int64(splitmix64(rng) mod 31'u64) - 10
        let cap = int64(6 + (splitmix64(rng) mod 22'u64))
        arcs.add(FlowArcInput(u: int32(u), v: int32(v), cap: cap, cost: cost))

  CirculationProblem(n: n, supply: supply, arcs: arcs)
