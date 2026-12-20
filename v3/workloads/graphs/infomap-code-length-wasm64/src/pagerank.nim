{.push checks: off.}

import mathdet
import graph

const
  TeleportProb* = 0.15

type
  PageRankResult* = object
    iters*: int32
    l1Residual*: float64
    danglingMass*: float64
    nodeEntropy*: float64

proc computeTeleportFlow*(g: var FlowGraph, maxIters: int32 = 300, tol: float64 = 1e-12): PageRankResult =
  ## Computes stationary PageRank distribution p under recorded uniform teleportation
  ## and converts edge weights into exact stationary transition flow f_{u->v}.
  let n = g.n
  let invN = 1.0 / float64(n)
  var p: array[MaxNodes, float64]
  var pNext: array[MaxNodes, float64]

  for i in 0 ..< n:
    p[i] = invN

  var iters: int32 = 0
  var l1Diff = 1.0
  var danglingMass = 0.0

  for it in 1 .. maxIters:
    iters = it
    danglingMass = 0.0
    for i in 0 ..< n:
      pNext[i] = 0.0
      if g.isDangling[i] != 0:
        danglingMass += p[i]

    let teleBase = invN * (TeleportProb + (1.0 - TeleportProb) * danglingMass)
    for i in 0 ..< n:
      pNext[i] = teleBase

    for u in 0 ..< n:
      let str = g.outStrength[u]
      if str > 1e-18:
        let scale = (1.0 - TeleportProb) * p[u] / str
        let s = g.fwdRow[u]
        let e = g.fwdRow[u + 1]
        for idx in s ..< e:
          let v = g.fwdCol[idx]
          pNext[v] += scale * g.fwdVal[idx]

    # Renormalize strictly to 1.0 to eliminate floating-point drift
    var sumP = 0.0
    for i in 0 ..< n:
      sumP += pNext[i]
    let invSum = 1.0 / sumP

    l1Diff = 0.0
    for i in 0 ..< n:
      let pn = pNext[i] * invSum
      l1Diff += absDet(pn - p[i])
      p[i] = pn

    if l1Diff < tol:
      break

  # Populate exact stationary node flows and edge link flows f_{u->v}
  var nodeEntropy = 0.0
  danglingMass = 0.0
  for u in 0 ..< n:
    g.nodeFlow[u] = p[u]
    g.nodeCount[u] = 1
    g.nodeSelfFlow[u] = 0.0
    if g.isDangling[u] != 0:
      g.nodeDangling[u] = p[u]
      danglingMass += p[u]
    else:
      g.nodeDangling[u] = 0.0
    nodeEntropy -= plogp(p[u])

  # Convert forward & reverse edge values from raw weights to exact link flow f_{u->v}
  for u in 0 ..< n:
    let str = g.outStrength[u]
    let scale = if str > 1e-18: (1.0 - TeleportProb) * p[u] / str else: 0.0
    for idx in g.fwdRow[u] ..< g.fwdRow[u + 1]:
      g.fwdVal[idx] = scale * g.fwdVal[idx]

  for v in 0 ..< n:
    for idx in g.revRow[v] ..< g.revRow[v + 1]:
      let u = g.revCol[idx]
      let str = g.outStrength[u]
      let scale = if str > 1e-18: (1.0 - TeleportProb) * p[u] / str else: 0.0
      g.revVal[idx] = scale * g.revVal[idx]

  PageRankResult(
    iters: iters,
    l1Residual: l1Diff,
    danglingMass: danglingMass,
    nodeEntropy: nodeEntropy
  )
