{.push checks: off.}

const
  MaxEntries* = 8
  MinEntries* = 3
  MaxNodes* = 1024
  StackCap* = 256

type
  AABB* = object
    minX*, minY*, maxX*, maxY*: float32

  RTreeNode* = object
    isLeaf*: bool
    count*: int32
    parent*: int32
    parentSlot*: int32
    bounds*: AABB
    maxZ*: int32
    entryBox*: array[MaxEntries, AABB]
    entryChild*: array[MaxEntries, int32]
    entryMaxZ*: array[MaxEntries, int32]

  RTree* = object
    root*: int32
    nodeCount*: int32
    nodes*: array[MaxNodes, RTreeNode]

proc aabbArea*(b: AABB): float32 {.inline.} =
  let w = b.maxX - b.minX
  let h = b.maxY - b.minY
  if w <= 0.0'f32 or h <= 0.0'f32: 0.0'f32 else: w * h

proc aabbUnion*(a, b: AABB): AABB {.inline.} =
  AABB(
    minX: (if a.minX < b.minX: a.minX else: b.minX),
    minY: (if a.minY < b.minY: a.minY else: b.minY),
    maxX: (if a.maxX > b.maxX: a.maxX else: b.maxX),
    maxY: (if a.maxY > b.maxY: a.maxY else: b.maxY)
  )

proc aabbIntersects*(a, b: AABB): bool {.inline.} =
  a.minX <= b.maxX and a.maxX >= b.minX and a.minY <= b.maxY and a.maxY >= b.minY

proc aabbContains*(b: AABB, x, y: float32): bool {.inline.} =
  x >= b.minX and x <= b.maxX and y >= b.minY and y <= b.maxY

proc recomputeNodeSummary(tree: var RTree, nid: int32) =
  let c = tree.nodes[nid].count
  if c <= 0:
    tree.nodes[nid].bounds = AABB(minX: 0, minY: 0, maxX: 0, maxY: 0)
    tree.nodes[nid].maxZ = -2147483647'i32
    return
  var b = tree.nodes[nid].entryBox[0]
  var mz = tree.nodes[nid].entryMaxZ[0]
  for i in 1 ..< c:
    b = aabbUnion(b, tree.nodes[nid].entryBox[i])
    if tree.nodes[nid].entryMaxZ[i] > mz:
      mz = tree.nodes[nid].entryMaxZ[i]
  tree.nodes[nid].bounds = b
  tree.nodes[nid].maxZ = mz

proc allocNode(tree: var RTree, isLeaf: bool): int32 =
  if tree.nodeCount >= MaxNodes:
    return -1
  let idx = tree.nodeCount
  tree.nodeCount += 1
  tree.nodes[idx].isLeaf = isLeaf
  tree.nodes[idx].count = 0
  tree.nodes[idx].parent = -1
  tree.nodes[idx].parentSlot = -1
  tree.nodes[idx].maxZ = -2147483647'i32
  idx

proc initRTree*(tree: var RTree) =
  tree.nodeCount = 0
  tree.root = allocNode(tree, true)

proc chooseLeaf(tree: var RTree, box: AABB): int32 =
  var curr = tree.root
  while not tree.nodes[curr].isLeaf:
    let c = tree.nodes[curr].count
    var bestIdx = 0'i32
    var bestEnlarge = 1.0e30'f32
    var bestArea = 1.0e30'f32
    for i in 0'i32 ..< c:
      let eb = tree.nodes[curr].entryBox[i]
      let area = aabbArea(eb)
      let uArea = aabbArea(aabbUnion(eb, box))
      let enlarge = uArea - area
      if enlarge < bestEnlarge or (enlarge == bestEnlarge and area < bestArea):
        bestEnlarge = enlarge
        bestArea = area
        bestIdx = i
    curr = tree.nodes[curr].entryChild[bestIdx]
  curr

proc splitNode(tree: var RTree, nid: int32, extraBox: AABB, extraChild: int32, extraZ: int32): int32 =
  var allBox: array[MaxEntries + 1, AABB]
  var allChild: array[MaxEntries + 1, int32]
  var allZ: array[MaxEntries + 1, int32]
  var used: array[MaxEntries + 1, bool]

  let n = MaxEntries + 1
  for i in 0 ..< MaxEntries:
    allBox[i] = tree.nodes[nid].entryBox[i]
    allChild[i] = tree.nodes[nid].entryChild[i]
    allZ[i] = tree.nodes[nid].entryMaxZ[i]
    used[i] = false
  allBox[MaxEntries] = extraBox
  allChild[MaxEntries] = extraChild
  allZ[MaxEntries] = extraZ
  used[MaxEntries] = false

  # Quadratic pickSeeds: maximize dead area = area(union(i, j)) - area(i) - area(j)
  var seed1 = 0
  var seed2 = 1
  var worstWaste = -1.0e30'f32
  for i in 0 ..< n:
    let ai = aabbArea(allBox[i])
    for j in (i + 1) ..< n:
      let waste = aabbArea(aabbUnion(allBox[i], allBox[j])) - ai - aabbArea(allBox[j])
      if waste > worstWaste:
        worstWaste = waste
        seed1 = i
        seed2 = j

  let newNid = allocNode(tree, tree.nodes[nid].isLeaf)
  if newNid < 0:
    return -1

  tree.nodes[nid].count = 0
  tree.nodes[newNid].count = 0

  template assignTo(targetNid: int32, srcIdx: int) =
    let slot = tree.nodes[targetNid].count
    tree.nodes[targetNid].entryBox[slot] = allBox[srcIdx]
    tree.nodes[targetNid].entryChild[slot] = allChild[srcIdx]
    tree.nodes[targetNid].entryMaxZ[slot] = allZ[srcIdx]
    if not tree.nodes[targetNid].isLeaf:
      let ch = allChild[srcIdx]
      tree.nodes[ch].parent = targetNid
      tree.nodes[ch].parentSlot = slot
    tree.nodes[targetNid].count = slot + 1
    used[srcIdx] = true

  assignTo(nid, seed1)
  assignTo(newNid, seed2)
  var boxA = allBox[seed1]
  var boxB = allBox[seed2]
  var remaining = n - 2

  while remaining > 0:
    if tree.nodes[nid].count + remaining == MinEntries:
      for i in 0 ..< n:
        if not used[i]:
          assignTo(nid, i)
          boxA = aabbUnion(boxA, allBox[i])
      break
    if tree.nodes[newNid].count + remaining == MinEntries:
      for i in 0 ..< n:
        if not used[i]:
          assignTo(newNid, i)
          boxB = aabbUnion(boxB, allBox[i])
      break

    let areaA = aabbArea(boxA)
    let areaB = aabbArea(boxB)
    var bestItem = -1
    var maxDiff = -1.0'f32
    var bestGroupA = true

    for i in 0 ..< n:
      if used[i]: continue
      let dA = aabbArea(aabbUnion(boxA, allBox[i])) - areaA
      let dB = aabbArea(aabbUnion(boxB, allBox[i])) - areaB
      let diff = if dA > dB: dA - dB else: dB - dA
      if diff > maxDiff:
        maxDiff = diff
        bestItem = i
        if dA < dB:
          bestGroupA = true
        elif dB < dA:
          bestGroupA = false
        elif areaA < areaB:
          bestGroupA = true
        elif areaB < areaA:
          bestGroupA = false
        else:
          bestGroupA = tree.nodes[nid].count <= tree.nodes[newNid].count

    if bestGroupA:
      assignTo(nid, bestItem)
      boxA = aabbUnion(boxA, allBox[bestItem])
    else:
      assignTo(newNid, bestItem)
      boxB = aabbUnion(boxB, allBox[bestItem])
    remaining -= 1

  recomputeNodeSummary(tree, nid)
  recomputeNodeSummary(tree, newNid)
  newNid

proc insert*(tree: var RTree, box: AABB, itemId: int32, zOrder: int32): bool =
  var curr = chooseLeaf(tree, box)
  var addBox = box
  var addChild = itemId
  var addZ = zOrder
  var hasNew = true
  var splitBuddy = -1'i32

  while true:
    if hasNew:
      let c = tree.nodes[curr].count
      if c < MaxEntries:
        tree.nodes[curr].entryBox[c] = addBox
        tree.nodes[curr].entryChild[c] = addChild
        tree.nodes[curr].entryMaxZ[c] = addZ
        if not tree.nodes[curr].isLeaf:
          tree.nodes[addChild].parent = curr
          tree.nodes[addChild].parentSlot = c
        tree.nodes[curr].count = c + 1
        recomputeNodeSummary(tree, curr)
        splitBuddy = -1
        hasNew = false
      else:
        splitBuddy = splitNode(tree, curr, addBox, addChild, addZ)
        if splitBuddy < 0:
          return false
        if curr == tree.root:
          let newRoot = allocNode(tree, false)
          if newRoot < 0: return false
          tree.nodes[newRoot].entryBox[0] = tree.nodes[curr].bounds
          tree.nodes[newRoot].entryChild[0] = curr
          tree.nodes[newRoot].entryMaxZ[0] = tree.nodes[curr].maxZ
          tree.nodes[curr].parent = newRoot
          tree.nodes[curr].parentSlot = 0

          tree.nodes[newRoot].entryBox[1] = tree.nodes[splitBuddy].bounds
          tree.nodes[newRoot].entryChild[1] = splitBuddy
          tree.nodes[newRoot].entryMaxZ[1] = tree.nodes[splitBuddy].maxZ
          tree.nodes[splitBuddy].parent = newRoot
          tree.nodes[splitBuddy].parentSlot = 1

          tree.nodes[newRoot].count = 2
          recomputeNodeSummary(tree, newRoot)
          tree.root = newRoot
          return true
    else:
      recomputeNodeSummary(tree, curr)

    let p = tree.nodes[curr].parent
    if p < 0:
      return true
    let slot = tree.nodes[curr].parentSlot
    tree.nodes[p].entryBox[slot] = tree.nodes[curr].bounds
    tree.nodes[p].entryMaxZ[slot] = tree.nodes[curr].maxZ

    if splitBuddy >= 0:
      addBox = tree.nodes[splitBuddy].bounds
      addChild = splitBuddy
      addZ = tree.nodes[splitBuddy].maxZ
      hasNew = true
    curr = p

proc queryViewport*(tree: RTree, view: AABB, outIds: ptr UncheckedArray[int32], cap: int32): int32 =
  var stack: array[StackCap, int32]
  var sp = 0'i32
  var nOut = 0'i32

  if tree.root < 0 or not aabbIntersects(tree.nodes[tree.root].bounds, view):
    return 0

  stack[sp] = tree.root
  sp += 1

  while sp > 0:
    sp -= 1
    let nid = stack[sp]
    let c = tree.nodes[nid].count
    if tree.nodes[nid].isLeaf:
      for i in 0 ..< c:
        if aabbIntersects(tree.nodes[nid].entryBox[i], view):
          if nOut < cap:
            outIds[nOut] = tree.nodes[nid].entryChild[i]
            nOut += 1
    else:
      for i in 0 ..< c:
        if aabbIntersects(tree.nodes[nid].entryBox[i], view):
          if sp < StackCap:
            stack[sp] = tree.nodes[nid].entryChild[i]
            sp += 1
  nOut

proc queryPointCandidates*(tree: RTree, px, py: float32, outIds: ptr UncheckedArray[int32], cap: int32): int32 =
  var stack: array[StackCap, int32]
  var sp = 0'i32
  var nOut = 0'i32

  if tree.root < 0 or not aabbContains(tree.nodes[tree.root].bounds, px, py):
    return 0

  stack[sp] = tree.root
  sp += 1

  while sp > 0:
    sp -= 1
    let nid = stack[sp]
    let c = tree.nodes[nid].count
    if tree.nodes[nid].isLeaf:
      for i in 0 ..< c:
        if aabbContains(tree.nodes[nid].entryBox[i], px, py):
          if nOut < cap:
            outIds[nOut] = tree.nodes[nid].entryChild[i]
            nOut += 1
    else:
      for i in 0 ..< c:
        if aabbContains(tree.nodes[nid].entryBox[i], px, py):
          if sp < StackCap:
            stack[sp] = tree.nodes[nid].entryChild[i]
            sp += 1
  nOut
