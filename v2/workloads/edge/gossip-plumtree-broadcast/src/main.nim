import types, topology, plumtree

var gSim: PlumtreeSim

proc fnv1a64(h: uint64, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for i in 0..<8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  return x

proc hashSimState(hIn: uint64, sim: var PlumtreeSim, numMsgs: int32): uint64 =
  var h = hIn
  h = fnv1a64(h, sim.metrics.totalDelivered)
  h = fnv1a64(h, sim.metrics.eagerMsgs)
  h = fnv1a64(h, sim.metrics.ihaveMsgs)
  h = fnv1a64(h, sim.metrics.graftMsgs)
  h = fnv1a64(h, sim.metrics.pruneMsgs)
  h = fnv1a64(h, sim.metrics.duplicateEager)
  h = fnv1a64(h, sim.metrics.treeRepairs)
  h = fnv1a64(h, sim.metrics.maxLatencyTick)
  for i in 0..<sim.numNodes:
    h = fnv1a64(h, sim.nodes[i].receivedMask)
    h = fnv1a64(h, sim.nodes[i].eagerPeers[0])
    h = fnv1a64(h, sim.nodes[i].eagerPeers[1])
    h = fnv1a64(h, sim.nodes[i].lazyPeers[0])
    h = fnv1a64(h, sim.nodes[i].lazyPeers[1])
    for m in 0..<numMsgs:
      h = fnv1a64(h, uint64(sim.nodes[i].receivedHop[m]))
      h = fnv1a64(h, sim.nodes[i].receivedTick[m])
  return h

proc benchmark*(): uint64 {.exportc.} =
  var h: uint64 = 14695981039346656037'u64

  # Scenario 1: 96-node Regional Edge PoP overlay, 24 CDN purge invalidations
  # First few rounds prune redundant mesh edges into a low-latency spanning tree,
  # then mid-flight node/link failures force IHAVE -> GRAFT tree self-healing.
  buildRegionalPopOverlay(gSim, 96, 0xCAFE123499887766'u64)
  for m in 0..<10:
    let root = (m * 11) mod 96
    let digest = 0xA000000000000000'u64 or uint64(m * 1337 + 42)
    broadcastInvalidation(gSim, int32(root), int32(m), uint64(m) * 120'u64, digest)
  runUntilTick(gSim, 1400'u64)

  # Inject edge PoP churn + backbone fiber cuts (forces GRAFT repair via lazy IHAVE)
  injectNodeChurn(gSim, 12, true)
  injectNodeChurn(gSim, 47, true)
  injectLinkFailure(gSim, 18, 19, true)
  injectLinkFailure(gSim, 30, 36, true)
  injectLinkFailure(gSim, 60, 66, true)

  for m in 10..<20:
    let root = (m * 7 + 3) mod 96
    let digest = 0xB000000000000000'u64 or uint64(m * 2027 + 99)
    broadcastInvalidation(gSim, int32(root), int32(m), 1500'u64 + uint64(m - 10) * 150'u64, digest)
  runUntilTick(gSim, 3500'u64)

  # Recover churned nodes and run final wave
  injectNodeChurn(gSim, 12, false)
  injectLinkFailure(gSim, 18, 19, false)
  for m in 20..<28:
    let root = (m * 13 + 5) mod 96
    let digest = 0xC000000000000000'u64 or uint64(m * 4099 + 7)
    broadcastInvalidation(gSim, int32(root), int32(m), 3600'u64 + uint64(m - 20) * 140'u64, digest)
  runUntilTick(gSim, 6000'u64)

  if gSim.metrics.totalDelivered < 2400'u64 or gSim.metrics.pruneMsgs == 0'u64:
    return 0xDEAD0001'u64
  h = hashSimState(h, gSim, 28)

  # Scenario 2: 80-node Hub-and-Spoke CDN Backbone with core hub outage
  buildHubBackboneOverlay(gSim, 80, 0x1122334455667788'u64)
  for m in 0..<8:
    broadcastInvalidation(gSim, int32(m mod 8), int32(m), uint64(m) * 100'u64, 0xD000000000000000'u64 + uint64(m))
  runUntilTick(gSim, 1000'u64)

  # Take down two core hubs to test multi-hub GRAFT recovery
  injectNodeChurn(gSim, 2, true)
  injectNodeChurn(gSim, 5, true)
  for m in 8..<20:
    let root = 8 + ((m * 9) mod 72)
    broadcastInvalidation(gSim, int32(root), int32(m), 1100'u64 + uint64(m - 8) * 130'u64, 0xE000000000000000'u64 + uint64(m))
  runUntilTick(gSim, 5000'u64)

  if gSim.metrics.totalDelivered < 1400'u64 or gSim.metrics.graftMsgs == 0'u64:
    return 0xDEAD0002'u64
  h = hashSimState(h, gSim, 20)

  return h
