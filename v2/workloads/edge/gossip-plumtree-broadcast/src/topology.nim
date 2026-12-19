import types, event_heap

proc xorshift64*(s: var uint64): uint64 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  s = x
  return x

proc initSim*(sim: var PlumtreeSim, n: int32, ihaveTimeout: uint64, optDiff: int16) =
  sim.numNodes = n
  sim.ihaveTimeout = ihaveTimeout
  sim.optimizeDiff = optDiff
  heapReset(sim)
  sim.metrics = SimMetrics()
  for i in 0..<MaxNodes:
    bsClear(sim.linkDown[i])
    sim.nodes[i].alive = (i < n)
    sim.nodes[i].region = int8(i mod 6)
    bsClear(sim.nodes[i].peers)
    bsClear(sim.nodes[i].eagerPeers)
    bsClear(sim.nodes[i].lazyPeers)
    sim.nodes[i].receivedMask = 0'u64
    sim.nodes[i].missingHead = 0
    for m in 0..<MaxMsgs:
      sim.nodes[i].receivedHop[m] = 0'i16
      sim.nodes[i].receivedDigest[m] = 0'u64
      sim.nodes[i].receivedTick[m] = 0'u64
    for k in 0..<MaxMissing:
      sim.nodes[i].missing[k].active = false
    for j in 0..<MaxNodes:
      sim.rtt[i][j] = 0'u16

proc addUndirectedLink*(sim: var PlumtreeSim, u, v: int32, latency: uint16) =
  if u == v or u < 0 or v < 0 or u >= sim.numNodes or v >= sim.numNodes:
    return
  bsSet(sim.nodes[u].peers, v)
  bsSet(sim.nodes[v].peers, u)
  sim.rtt[u][v] = latency
  sim.rtt[v][u] = latency

# Regional edge PoP overlay: ring + intra-region mesh + trans-oceanic shortcuts
proc buildRegionalPopOverlay*(sim: var PlumtreeSim, n: int32, seedIn: uint64) =
  initSim(sim, n, 45'u64, 3'i16)
  var rng = seedIn
  for i in 0..<n:
    let next = (i + 1) mod n
    let latRing = uint16(8 + (xorshift64(rng) mod 14'u64))
    addUndirectedLink(sim, i, next, latRing)

    # Connect to 2 intra-region PoPs (same region = i mod 6)
    let hop1 = (i + 6) mod n
    let hop2 = (i + 12) mod n
    addUndirectedLink(sim, i, hop1, uint16(4 + (xorshift64(rng) mod 8'u64)))
    addUndirectedLink(sim, i, hop2, uint16(6 + (xorshift64(rng) mod 10'u64)))

    # Trans-regional long-haul shortcuts
    if (i and 3) == 0:
      let far = int32((uint64(i) + 19'u64 + (xorshift64(rng) mod 37'u64)) mod uint64(n))
      let latFar = uint16(35 + (xorshift64(rng) mod 55'u64))
      addUndirectedLink(sim, i, far, latFar)

  # Initialize Plumtree: initially all neighbors are eagerPeers (or half eager / half lazy)
  for i in 0..<n:
    sim.nodes[i].eagerPeers = sim.nodes[i].peers
    bsClear(sim.nodes[i].lazyPeers)

# Hub-and-spoke CDN tier overlay with cross-hub mesh
proc buildHubBackboneOverlay*(sim: var PlumtreeSim, n: int32, seedIn: uint64) =
  initSim(sim, n, 40'u64, 2'i16)
  var rng = seedIn
  let numHubs = 8'i32
  # Full mesh among core hubs 0..7
  for u in 0..<numHubs:
    for v in (u + 1)..<numHubs:
      addUndirectedLink(sim, u, v, uint16(18 + (xorshift64(rng) mod 30'u64)))
  # Edge PoPs connect to 2 hubs + 2 nearby edge siblings
  for i in numHubs..<n:
    let h1 = i mod numHubs
    let h2 = (i + 3) mod numHubs
    addUndirectedLink(sim, i, h1, uint16(5 + (xorshift64(rng) mod 12'u64)))
    addUndirectedLink(sim, i, h2, uint16(9 + (xorshift64(rng) mod 16'u64)))
    let sib = numHubs + ((i - numHubs + 1) mod (n - numHubs))
    addUndirectedLink(sim, i, sib, uint16(3 + (xorshift64(rng) mod 7'u64)))
    if (i and 7) == 0:
      let alt = numHubs + int32(xorshift64(rng) mod uint64(n - numHubs))
      addUndirectedLink(sim, i, alt, uint16(12 + (xorshift64(rng) mod 20'u64)))

  for i in 0..<n:
    sim.nodes[i].eagerPeers = sim.nodes[i].peers
    bsClear(sim.nodes[i].lazyPeers)
