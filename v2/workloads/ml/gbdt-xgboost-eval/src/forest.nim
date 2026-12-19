{.push checks: off.}

const
  NUM_TREES* = 64
  NUM_CLASSES* = 4
  TREE_DEPTH* = 5
  NODES_PER_TREE* = (1 shl (TREE_DEPTH + 1)) - 1 # 63 nodes per complete binary tree
  NUM_FEATURES* = 32
  NUM_SAMPLES* = 512

  FLAG_IS_LEAF* = 1'u16
  FLAG_DEFAULT_LEFT* = 2'u16

type
  XGBNode* = object
    splitOrLeaf*: float32
    leftChild*: int32
    rightChild*: int32
    featureIdx*: uint16
    flags*: uint16

  XGBForest* = object
    nodes*: seq[XGBNode]
    treeOffsets*: array[NUM_TREES, int32]
    treeClass*: array[NUM_TREES, int32]

proc splitmix64*(s_in: uint64): uint64 {.inline.} =
  var s = s_in + 0x9e3779b97f4a7c15'u64
  s = (s xor (s shr 30)) * 0xbf58476d1ce4e5b9'u64
  s = (s xor (s shr 27)) * 0x94d049bb133111eb'u64
  s xor (s shr 31)

proc isF32NaN*(x: float32): bool {.inline.} =
  let bits = cast[uint32](x)
  ((bits and 0x7F800000'u32) == 0x7F800000'u32) and ((bits and 0x007FFFFF'u32) != 0'u32)

proc buildForest*(seed: uint64): XGBForest =
  var forest: XGBForest
  forest.nodes = newSeq[XGBNode](NUM_TREES * NODES_PER_TREE)
  var rng = seed
  let lr = 0.08'f32

  for t in 0 ..< NUM_TREES:
    let base = int32(t * NODES_PER_TREE)
    forest.treeOffsets[t] = base
    forest.treeClass[t] = int32(t mod NUM_CLASSES)

    for n in 0 ..< NODES_PER_TREE:
      let left = 2 * n + 1
      let right = 2 * n + 2
      rng = splitmix64(rng)
      if left >= NODES_PER_TREE:
        # Leaf node with shrinkage-scaled leaf weight
        let u = float32(rng and 0xFFFF'u64) / 65536.0'f32 * 2.0'f32 - 1.0'f32
        let classBias = if (t mod NUM_CLASSES) == 0: 0.05'f32 else: -0.02'f32
        forest.nodes[base + int32(n)] = XGBNode(
          splitOrLeaf: (u * 0.85'f32 + classBias) * lr,
          leftChild: -1'i32,
          rightChild: -1'i32,
          featureIdx: 0'u16,
          flags: FLAG_IS_LEAF
        )
      else:
        let fIdx = uint16((rng shr 16) mod uint64(NUM_FEATURES))
        let defLeft = if ((rng shr 32) and 1'u64) != 0'u64: FLAG_DEFAULT_LEFT else: 0'u16
        rng = splitmix64(rng)
        let thr = (float32(rng and 0xFFFF'u64) / 65536.0'f32 * 2.0'f32 - 1.0'f32) * 1.35'f32
        forest.nodes[base + int32(n)] = XGBNode(
          splitOrLeaf: thr,
          leftChild: base + int32(left),
          rightChild: base + int32(right),
          featureIdx: fIdx,
          flags: defLeft
        )
  forest

proc synthesizeFeatureMatrix*(seed: uint64): seq[float32] =
  result = newSeq[float32](NUM_SAMPLES * NUM_FEATURES)
  var rng = seed
  let qnan = cast[float32](0x7FC00000'u32)
  for s in 0 ..< NUM_SAMPLES:
    let classHint = float32(s mod NUM_CLASSES) * 0.25'f32 - 0.375'f32
    for f in 0 ..< NUM_FEATURES:
      rng = splitmix64(rng)
      # Inject ~9% missing values (IEEE-754 qNaN) to exercise default-direction flags
      if (rng and 0xFF'u64) < 23'u64:
        result[s * NUM_FEATURES + f] = qnan
      else:
        let u = float32((rng shr 8) and 0xFFFF'u64) / 65536.0'f32 * 2.0'f32 - 1.0'f32
        result[s * NUM_FEATURES + f] = u * 1.4'f32 + classHint

proc evalSingleTree*(nodes: openArray[XGBNode], rootIdx: int32, featRow: ptr float32): float32 {.inline.} =
  var idx = rootIdx
  while true:
    let node = nodes[idx]
    if (node.flags and FLAG_IS_LEAF) != 0'u16:
      return node.splitOrLeaf
    let val = cast[ptr UncheckedArray[float32]](featRow)[int(node.featureIdx)]
    if isF32NaN(val):
      idx = if (node.flags and FLAG_DEFAULT_LEFT) != 0'u16: node.leftChild else: node.rightChild
    elif val < node.splitOrLeaf:
      idx = node.leftChild
    else:
      idx = node.rightChild

proc evalForestMargins*(forest: XGBForest, features: seq[float32], margins: var seq[float32]) =
  for i in 0 ..< margins.len:
    margins[i] = 0.0'f32

  for s in 0 ..< NUM_SAMPLES:
    let featRow = unsafeAddr features[s * NUM_FEATURES]
    let mBase = s * NUM_CLASSES
    for t in 0 ..< NUM_TREES:
      let cls = int(forest.treeClass[t])
      let leaf = evalSingleTree(forest.nodes, forest.treeOffsets[t], featRow)
      margins[mBase + cls] += leaf
