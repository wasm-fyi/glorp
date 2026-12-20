{.push checks: off.}

import mathdet
import graph
import pagerank
import optimizer

proc glorp_heap_reset() {.importc.}

var gOrig: FlowGraph
var gWs: OptimizerWorkspace

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # Workload 1: 256-node 8-cluster directed block flow network
  generateBlockFlowNetwork(gOrig, gWs.edgeBuf, 256, 8, 0x1F2E3D4C5A6B7C8D'u64)
  let pr1 = computeTeleportFlow(gOrig, 300, 1e-12)
  if pr1.l1Residual > 1e-8:
    return 0xDEAD0001'u64
  let r1 = runMultilevelInfomap(gOrig, pr1.nodeEntropy, 0xA5A5F00D11223344'u64, gWs)
  if r1.finalL > r1.singletonL + 1e-9 or r1.finalL > r1.oneModuleL + 1e-9:
    return 0xDEAD0002'u64

  # Workload 2: 320-node 16-micro / 4-macro hierarchical flow network
  generateHierarchicalFlowNetwork(gOrig, gWs.edgeBuf, 320, 0x9E3779B97F4A7C15'u64)
  let pr2 = computeTeleportFlow(gOrig, 300, 1e-12)
  if pr2.l1Residual > 1e-8:
    return 0xDEAD0003'u64
  let r2 = runMultilevelInfomap(gOrig, pr2.nodeEntropy, 0xCAFEBABE00001337'u64, gWs)
  if r2.finalL > r2.singletonL + 1e-9 or r2.finalL > r2.oneModuleL + 1e-9:
    return 0xDEAD0004'u64

  # Workload 3: 192-node 6-cluster asymmetric flow network
  generateBlockFlowNetwork(gOrig, gWs.edgeBuf, 192, 6, 0x5566778899AABBCC'u64)
  let pr3 = computeTeleportFlow(gOrig, 300, 1e-12)
  if pr3.l1Residual > 1e-8:
    return 0xDEAD0005'u64
  let r3 = runMultilevelInfomap(gOrig, pr3.nodeEntropy, 0xDEAD102938475601'u64, gWs)
  if r3.finalL > r3.singletonL + 1e-9 or r3.finalL > r3.oneModuleL + 1e-9:
    return 0xDEAD0006'u64

  for r in [r1, r2, r3]:
    digest = fnvMixF64(digest, r.singletonL)
    digest = fnvMixF64(digest, r.oneModuleL)
    digest = fnvMixF64(digest, r.finalL)
    digest = fnvMixU64(digest, uint64(r.numModules))
    digest = fnvMixU64(digest, uint64(r.totalMoves))
    digest = fnvMixU64(digest, uint64(r.coarsenLevels))
    for i in 0 ..< 192:
      digest = fnvMixU64(digest, uint64(r.modAssign[i]))

  digest = fnvMixF64(digest, pr1.nodeEntropy)
  digest = fnvMixF64(digest, pr2.nodeEntropy)
  digest = fnvMixF64(digest, pr3.nodeEntropy)
  digest
