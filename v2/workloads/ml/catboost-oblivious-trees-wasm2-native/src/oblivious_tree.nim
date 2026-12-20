import std/math

const
  TreeDepth* = 6
  NumLeaves* = 64
  NumTrees* = 48
  NumFeatures* = 32
  BatchSize* = 512

type
  ObliviousTree* = object
    features*: array[TreeDepth, uint16]
    thresholds*: array[TreeDepth, float32]
    leaves*: array[NumLeaves, float32]

  CatBoostModel* = object
    baseBias*: float32
    treeScale*: float32
    trees*: array[NumTrees, ObliviousTree]
    batch*: array[BatchSize, array[NumFeatures, float32]]
    leafHist*: array[NumLeaves, uint32]
    probs*: array[BatchSize, float32]

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc nextF32(state: var uint64): float32 {.inline.} =
  let bits = splitmix64(state) shr 40
  float32(bits) * (1.0'f32 / float32(1'u32 shl 24))

proc initModel*(m: var CatBoostModel, seed: uint64) =
  var rng = seed
  m.baseBias = -0.15'f32
  m.treeScale = 0.08'f32

  for l in 0 ..< NumLeaves:
    m.leafHist[l] = 0'u32

  for t in 0 ..< NumTrees:
    for d in 0 ..< TreeDepth:
      let f = uint16((splitmix64(rng) mod uint64(NumFeatures)))
      m.trees[t].features[d] = f
      m.trees[t].thresholds[d] = (nextF32(rng) - 0.5'f32) * 2.2'f32
    for l in 0 ..< NumLeaves:
      # Symmetric oblivious leaf weights correlated with parity and bit count
      let pop = float32((l and 1) + ((l shr 2) and 1) + ((l shr 4) and 1)) - 1.5'f32
      m.trees[t].leaves[l] = pop * 0.35'f32 + (nextF32(rng) - 0.5'f32) * 0.8'f32

  for s in 0 ..< BatchSize:
    for f in 0 ..< NumFeatures:
      m.batch[s][f] = (nextF32(rng) - 0.5'f32) * 3.0'f32
    m.probs[s] = 0.0'f32

proc evalTreeBranchless*(t: ObliviousTree, row: array[NumFeatures, float32]): tuple[val: float32, idx: uint32] {.inline.} =
  var idx = 0'u32
  idx = (idx shl 1) or uint32(ord(row[t.features[0]] > t.thresholds[0]))
  idx = (idx shl 1) or uint32(ord(row[t.features[1]] > t.thresholds[1]))
  idx = (idx shl 1) or uint32(ord(row[t.features[2]] > t.thresholds[2]))
  idx = (idx shl 1) or uint32(ord(row[t.features[3]] > t.thresholds[3]))
  idx = (idx shl 1) or uint32(ord(row[t.features[4]] > t.thresholds[4]))
  idx = (idx shl 1) or uint32(ord(row[t.features[5]] > t.thresholds[5]))
  result = (t.leaves[idx], idx)

proc evalTreeReference*(t: ObliviousTree, row: array[NumFeatures, float32]): tuple[val: float32, idx: uint32] =
  var idx = 0'u32
  for d in 0 ..< TreeDepth:
    idx = idx shl 1
    if row[t.features[d]] > t.thresholds[d]:
      idx = idx or 1'u32
  result = (t.leaves[idx], idx)

proc sigmoid(x: float32): float32 {.inline.} =
  let cx = if x > 20.0'f32: 20.0'f32 elif x < -20.0'f32: -20.0'f32 else: x
  1.0'f32 / (1.0'f32 + exp(-cx))

proc evaluateBatch*(m: var CatBoostModel): uint64 =
  var idxCheckXor = 0'u64
  for s in 0 ..< BatchSize:
    var sum = m.baseBias
    for t in 0 ..< NumTrees:
      let (leafVal, leafIdx) = evalTreeBranchless(m.trees[t], m.batch[s])
      sum += m.treeScale * leafVal
      inc m.leafHist[leafIdx]
      idxCheckXor = idxCheckXor xor (uint64(leafIdx) shl ((t and 7) * 8))
    m.probs[s] = sigmoid(sum)
  result = idxCheckXor
