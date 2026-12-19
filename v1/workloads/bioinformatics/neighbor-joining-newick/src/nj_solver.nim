{.push checks: off.}

import types

proc addTreeEdge(tree: var PhyloTree, u, v: int32, w: float64) {.inline.} =
  let du = tree.nodes[u].degree
  let dv = tree.nodes[v].degree
  tree.nodes[u].neighbors[du] = AdjEdge(to: v, length: w)
  tree.nodes[u].degree = du + 1
  tree.nodes[v].neighbors[dv] = AdjEdge(to: u, length: w)
  tree.nodes[v].degree = dv + 1
  tree.totalLength += w

# Saitou-Nei Neighbor-Joining O(n^3) Q-matrix solver
proc buildNeighborJoiningTree*(mat: DistMatrix, tree: var PhyloTree) =
  let n = mat.n
  tree.numLeaves = n
  tree.numNodes = n
  tree.totalLength = 0.0

  for i in 0 ..< MAX_NODES:
    tree.nodes[i].degree = 0
    tree.nodes[i].taxonId = -1

  for i in 0 ..< n:
    tree.nodes[i].taxonId = i

  var workD: array[MAX_TAXA * MAX_TAXA, float64]
  var active: array[MAX_TAXA, bool]
  var clusterNode: array[MAX_TAXA, int32]
  var rowSum: array[MAX_TAXA, float64]

  for i in 0 ..< n:
    active[i] = true
    clusterNode[i] = i
    for j in 0 ..< n:
      workD[idx(n, i, j)] = mat.data[idx(n, i, j)]

  var remaining = n
  while remaining > 2:
    # Compute row sums over active taxa
    for i in 0 ..< n:
      if active[i]:
        var s = 0.0
        for j in 0 ..< n:
          if active[j]:
            s += workD[idx(n, i, j)]
        rowSum[i] = s

    # Minimize Q(i, j) = (r - 2) * D(i, j) - rowSum[i] - rowSum[j]
    var bestQ = 1e300
    var bestI: int32 = -1
    var bestJ: int32 = -1
    let rm2 = float64(remaining - 2)

    for i in 0 ..< n:
      if not active[i]: continue
      for j in (i + 1) ..< n:
        if not active[j]: continue
        let q = rm2 * workD[idx(n, i, j)] - rowSum[i] - rowSum[j]
        if q < bestQ:
          bestQ = q
          bestI = i
          bestJ = j

    let dij = workD[idx(n, bestI, bestJ)]
    var li = 0.5 * dij + (rowSum[bestI] - rowSum[bestJ]) / (2.0 * rm2)
    var lj = dij - li
    if li < 0.0:
      lj += li
      li = 0.0
    if lj < 0.0:
      li += lj
      lj = 0.0

    # Create new internal node and attach bestI, bestJ
    let newNode = tree.numNodes
    tree.numNodes += 1
    addTreeEdge(tree, newNode, clusterNode[bestI], li)
    addTreeEdge(tree, newNode, clusterNode[bestJ], lj)

    # Update distance matrix from new cluster (stored in slot bestI) to all other active k
    for k in 0 ..< n:
      if not active[k] or k == bestI or k == bestJ: continue
      let dk = 0.5 * (workD[idx(n, bestI, k)] + workD[idx(n, bestJ, k)] - dij)
      workD[idx(n, bestI, k)] = dk
      workD[idx(n, k, bestI)] = dk
    workD[idx(n, bestI, bestI)] = 0.0

    clusterNode[bestI] = newNode
    active[bestJ] = false
    remaining -= 1

  # Join final 2 active clusters with single remaining edge
  var lastA: int32 = -1
  var lastB: int32 = -1
  for i in 0 ..< n:
    if active[i]:
      if lastA < 0: lastA = i
      else: lastB = i
  if lastA >= 0 and lastB >= 0:
    var w = workD[idx(n, lastA, lastB)]
    if w < 0.0: w = 0.0
    addTreeEdge(tree, clusterNode[lastA], clusterNode[lastB], w)

{.pop.}
