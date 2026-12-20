import oblivious_tree

proc glorp_heap_reset() {.importc.}

var
  gModel: CatBoostModel

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  initModel(gModel, 0x4341_5442_2026_0006'u64)

  # Golden verification: branchless 6-bit index == reference level-by-level traversal
  for s in 0 ..< 16:
    for t in 0 ..< NumTrees:
      let b = evalTreeBranchless(gModel.trees[t], gModel.batch[s])
      let r = evalTreeReference(gModel.trees[t], gModel.batch[s])
      if b.idx != r.idx or b.val != r.val:
        return 0xDEAD0001'u64

  let idxXor = evaluateBatch(gModel)

  var h = 14695981039346656037'u64
  h = fnv64(h, idxXor)

  var histSum = 0'u64
  for l in 0 ..< NumLeaves:
    histSum += uint64(gModel.leafHist[l])
    h = fnv64(h, uint64(gModel.leafHist[l]))
  if histSum != uint64(BatchSize * NumTrees):
    return 0xDEAD0002'u64

  for s in 0 ..< BatchSize:
    let q = uint64(gModel.probs[s] * 1000000.0'f32 + 0.5'f32)
    h = fnv64(h, q)

  result = h
