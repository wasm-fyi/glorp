{.push checks: off.}

import mathdet
import graph
import pagerank

type
  ModuleStats* = object
    flow*: float64       # P_m = sum_{u in m} p_u
    count*: int32        # n_m = sum_{u in m} nodeCount[u]
    dangling*: float64   # d_m = sum_{u in m} nodeDangling[u]
    intraFlow*: float64  # f_{m->m} = sum_{u,v in m} f_{uv} + sum_{u in m} nodeSelfFlow[u]
    exitFlow*: float64   # q_m

  PartitionState* = object
    modOf*: array[MaxNodes, int32]
    mods*: array[MaxNodes, ModuleStats]
    numMods*: int32
    totalNodes*: int32
    nodeEntropy*: float64
    sumExit*: float64
    sumExitPlogp*: float64
    sumStayPlogp*: float64
    codeLength*: float64

proc computeModuleExit*(m: ModuleStats, totalNodes: int32): float64 {.inline.} =
  if m.count <= 0:
    return 0.0
  let teleOut = float64(totalNodes - m.count) / float64(totalNodes)
  let teleFlow = teleOut * (TeleportProb * m.flow + (1.0 - TeleportProb) * m.dangling)
  let linkOut = (1.0 - TeleportProb) * (m.flow - m.dangling) - m.intraFlow
  let q = teleFlow + linkOut
  if q > 0.0: q else: 0.0

proc recomputeTerms*(st: var PartitionState, g: FlowGraph) =
  let n = g.n
  st.totalNodes = g.totalNodes
  for i in 0 ..< n:
    st.mods[i] = ModuleStats(flow: 0.0, count: 0, dangling: 0.0, intraFlow: 0.0, exitFlow: 0.0)

  for u in 0 ..< n:
    let m = st.modOf[u]
    st.mods[m].flow += g.nodeFlow[u]
    st.mods[m].count += g.nodeCount[u]
    st.mods[m].dangling += g.nodeDangling[u]
    st.mods[m].intraFlow += g.nodeSelfFlow[u]

  for u in 0 ..< n:
    let mu = st.modOf[u]
    for idx in g.fwdRow[u] ..< g.fwdRow[u + 1]:
      let v = g.fwdCol[idx]
      if st.modOf[v] == mu:
        st.mods[mu].intraFlow += g.fwdVal[idx]

  st.sumExit = 0.0
  st.sumExitPlogp = 0.0
  st.sumStayPlogp = 0.0
  st.numMods = 0
  for m in 0 ..< n:
    if st.mods[m].count > 0:
      inc st.numMods
      let q = computeModuleExit(st.mods[m], st.totalNodes)
      st.mods[m].exitFlow = q
      st.sumExit += q
      st.sumExitPlogp += plogp(q)
      st.sumStayPlogp += plogp(q + st.mods[m].flow)

  st.codeLength = plogp(st.sumExit) - 2.0 * st.sumExitPlogp + st.sumStayPlogp + st.nodeEntropy

proc initSingletonPartition*(st: var PartitionState, g: FlowGraph, nodeEntropy: float64) =
  st.nodeEntropy = nodeEntropy
  for u in 0 ..< g.n:
    st.modOf[u] = u
  recomputeTerms(st, g)

proc initOneModulePartition*(st: var PartitionState, g: FlowGraph, nodeEntropy: float64) =
  st.nodeEntropy = nodeEntropy
  for u in 0 ..< g.n:
    st.modOf[u] = 0
  recomputeTerms(st, g)

proc evalMoveDelta*(
  st: PartitionState,
  g: FlowGraph,
  u: int32,
  dstMod: int32,
  flowToSrc: float64,
  flowFromSrc: float64,
  flowToDst: float64,
  flowFromDst: float64
): float64 {.inline.} =
  ## Exact O(1) Map Equation delta L(M') - L(M) for moving node u from srcMod to dstMod.
  let srcMod = st.modOf[u]
  if srcMod == dstMod:
    return 0.0

  let oldSrc = st.mods[srcMod]
  let oldDst = st.mods[dstMod]

  var newSrc = oldSrc
  newSrc.flow -= g.nodeFlow[u]
  newSrc.count -= g.nodeCount[u]
  newSrc.dangling -= g.nodeDangling[u]
  newSrc.intraFlow -= (g.nodeSelfFlow[u] + flowToSrc + flowFromSrc)
  newSrc.exitFlow = computeModuleExit(newSrc, st.totalNodes)

  var newDst = oldDst
  newDst.flow += g.nodeFlow[u]
  newDst.count += g.nodeCount[u]
  newDst.dangling += g.nodeDangling[u]
  newDst.intraFlow += (g.nodeSelfFlow[u] + flowToDst + flowFromDst)
  newDst.exitFlow = computeModuleExit(newDst, st.totalNodes)

  let newSumExit = st.sumExit - oldSrc.exitFlow - oldDst.exitFlow + newSrc.exitFlow + newDst.exitFlow
  let newSumExitPlogp = st.sumExitPlogp - plogp(oldSrc.exitFlow) - plogp(oldDst.exitFlow) + plogp(newSrc.exitFlow) + plogp(newDst.exitFlow)
  let newSumStayPlogp = st.sumStayPlogp - plogp(oldSrc.flow + oldSrc.exitFlow) - plogp(oldDst.flow + oldDst.exitFlow) + plogp(newSrc.flow + newSrc.exitFlow) + plogp(newDst.flow + newDst.exitFlow)

  let newL = plogp(newSumExit) - 2.0 * newSumExitPlogp + newSumStayPlogp + st.nodeEntropy
  newL - st.codeLength

proc applyMove*(
  st: var PartitionState,
  g: FlowGraph,
  u: int32,
  dstMod: int32,
  flowToSrc: float64,
  flowFromSrc: float64,
  flowToDst: float64,
  flowFromDst: float64
) =
  let srcMod = st.modOf[u]
  if srcMod == dstMod: return

  let oldSrc = st.mods[srcMod]
  let oldDst = st.mods[dstMod]

  var newSrc = oldSrc
  newSrc.flow -= g.nodeFlow[u]
  newSrc.count -= g.nodeCount[u]
  newSrc.dangling -= g.nodeDangling[u]
  newSrc.intraFlow -= (g.nodeSelfFlow[u] + flowToSrc + flowFromSrc)
  newSrc.exitFlow = computeModuleExit(newSrc, st.totalNodes)

  var newDst = oldDst
  newDst.flow += g.nodeFlow[u]
  newDst.count += g.nodeCount[u]
  newDst.dangling += g.nodeDangling[u]
  newDst.intraFlow += (g.nodeSelfFlow[u] + flowToDst + flowFromDst)
  newDst.exitFlow = computeModuleExit(newDst, st.totalNodes)

  if oldSrc.count > 0 and newSrc.count == 0:
    dec st.numMods
  if oldDst.count == 0 and newDst.count > 0:
    inc st.numMods

  st.mods[srcMod] = newSrc
  st.mods[dstMod] = newDst
  st.modOf[u] = dstMod

  st.sumExit = st.sumExit - oldSrc.exitFlow - oldDst.exitFlow + newSrc.exitFlow + newDst.exitFlow
  st.sumExitPlogp = st.sumExitPlogp - plogp(oldSrc.exitFlow) - plogp(oldDst.exitFlow) + plogp(newSrc.exitFlow) + plogp(newDst.exitFlow)
  st.sumStayPlogp = st.sumStayPlogp - plogp(oldSrc.flow + oldSrc.exitFlow) - plogp(oldDst.flow + oldDst.exitFlow) + plogp(newSrc.flow + newSrc.exitFlow) + plogp(newDst.flow + newDst.exitFlow)
  st.codeLength = plogp(st.sumExit) - 2.0 * st.sumExitPlogp + st.sumStayPlogp + st.nodeEntropy
