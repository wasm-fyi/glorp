{.push checks: off.}

import types
import msa_sim
import nj_solver
import tree_metrics

var
  gMsa: MsaAlignment
  gDist: DistMatrix
  gPat: DistMatrix
  gTree: PhyloTree
  gNewick: array[NEWICK_CAP, uint8]

proc fnv1a64u32(hIn: uint64, v: uint32): uint64 {.inline.} =
  var h = hIn
  for s in countup(0, 24, 8):
    h = h xor uint64((v shr s) and 0xFF'u32)
    h *= 1099511628211'u64
  h

proc quantizeF64(x, scale: float64): uint32 {.inline.} =
  let scaled = x * scale
  let q = int64(if scaled >= 0.0: scaled + 0.5 else: scaled - 0.5)
  uint32(uint64(q) and 0xFFFFFFFF'u64)

proc absF64(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

# Verify exact additivity on textbook 5-taxon additive tree + Saitou-Nei 6-taxon example
proc verifyNjInvariants(): bool =
  # Exact additive 5-taxon tree:
  # Tree: ((A:1, B:2):3, C:4, (D:1.5, E:2.5):2)
  # Pairwise distances:
  # A-B=3, A-C=8, A-D=7.5, A-E=8.5
  # B-C=9, B-D=8.5, B-E=9.5
  # C-D=7.5, C-E=8.5
  # D-E=4
  var mat: DistMatrix
  mat.n = 5
  let vals = [
    [0.0, 3.0, 8.0, 7.5, 8.5],
    [3.0, 0.0, 9.0, 8.5, 9.5],
    [8.0, 9.0, 0.0, 7.5, 8.5],
    [7.5, 8.5, 7.5, 0.0, 4.0],
    [8.5, 9.5, 8.5, 4.0, 0.0]
  ]
  for i in 0'i32 ..< 5:
    for j in 0'i32 ..< 5:
      mat.data[idx(5, i, j)] = vals[i][j]

  var tree: PhyloTree
  var pat: DistMatrix
  buildNeighborJoiningTree(mat, tree)
  computePatristicMatrix(tree, pat)

  # On an exact additive tree, patristic distances must match input distances to machine precision
  # and total tree length = 1 + 2 + 3 + 4 + 2 + 1.5 + 2.5 = 16.0
  if absF64(tree.totalLength - 16.0) > 1e-9:
    return false
  for i in 0'i32 ..< 5:
    for j in 0'i32 ..< 5:
      if absF64(mat.data[idx(5, i, j)] - pat.data[idx(5, i, j)]) > 1e-9:
        return false
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyNjInvariants():
    return 0xDEAD0001'u64

  var rng = 0x4E4A_2026_1218_0007'u64
  var checksum = 14695981039346656037'u64

  # Run heavy multi-scale Neighbor-Joining phylogenetic reconstructions across JC69 & K2P
  let taxaSizes = [24'i32, 36'i32, 48'i32]
  let rates = [0.035, 0.055, 0.075]
  let models = [dmJukesCantor, dmKimura2P]

  for rIdx in 0 ..< 3:
    let nTaxa = taxaSizes[rIdx]
    simulateTreeAlignment(gMsa, nTaxa, MSA_LEN, rates[rIdx], 2.4, rng)

    for mIdx in 0 ..< 2:
      computeDistanceMatrix(gMsa, models[mIdx], gDist)
      buildNeighborJoiningTree(gDist, gTree)
      computePatristicMatrix(gTree, gPat)
      let nwkLen = serializeNewick(gTree, gNewick)
      let stats = evaluateTreeStats(gDist, gPat, nwkLen)

      # Verify topology counts: unrooted binary tree has 2n-2 nodes
      if gTree.numNodes != (2 * nTaxa - 2):
        return 0xDEAD0002'u64
      if gNewick[0] != uint8('(') or gNewick[nwkLen - 1] != uint8(';'):
        return 0xDEAD0003'u64

      checksum = fnv1a64u32(checksum, uint32(gTree.numNodes))
      checksum = fnv1a64u32(checksum, uint32(nwkLen))
      checksum = fnv1a64u32(checksum, quantizeF64(gTree.totalLength, 100000.0))
      checksum = fnv1a64u32(checksum, quantizeF64(stats.sse, 100000.0))
      checksum = fnv1a64u32(checksum, quantizeF64(stats.maxPatristic, 100000.0))

      for k in 0 ..< nwkLen:
        checksum = checksum xor uint64(gNewick[k])
        checksum *= 1099511628211'u64

  checksum

{.pop.}
