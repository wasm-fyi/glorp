import bitstream

const
  ALPHABET_SIZE* = 256
  MAX_NODES* = 513 # 256 symbol leaves + 1 NYT leaf + 256 internal nodes
  ROOT_IDX* = 512'i32
  SYM_NYT* = -2'i32
  SYM_INTERNAL* = -1'i32
  MAX_WEIGHT* = 0x7FFF_FFFF'u32

type
  VitterNode* = object
    parent*: int32
    left*: int32
    right*: int32
    symbol*: int32
    weight*: uint32
    isLeaf*: bool

  # Weight-block leader metadata indexed by block slot
  WeightBlock* = object
    weight*: uint32
    isInternal*: bool
    firstSlot*: int32
    lastSlot*: int32

  VitterTree* = object
    nodes*: array[MAX_NODES, VitterNode]
    symNode*: array[ALPHABET_SIZE, int32]
    blockLeader*: array[MAX_NODES, int32] # cached block leader pointer per node slot
    nyt*: int32
    blocks*: array[MAX_NODES, WeightBlock]
    blockCount*: int32
    nodeBlock*: array[MAX_NODES, int32]
    swapCount*: uint32
    slideCount*: uint32
    spawnCount*: uint32

proc wasmTrap*() {.importc: "__builtin_trap", nodecl, noreturn.}

proc initVitterTree*(t: var VitterTree) =
  for i in 0 ..< ALPHABET_SIZE:
    t.symNode[i] = -1'i32
  for i in 0 ..< MAX_NODES:
    t.nodes[i] = VitterNode(
      parent: -1'i32,
      left: -1'i32,
      right: -1'i32,
      symbol: SYM_INTERNAL,
      weight: 0'u32,
      isLeaf: false
    )
    t.blockLeader[i] = int32(i)
    t.nodeBlock[i] = -1'i32

  t.nyt = ROOT_IDX
  t.nodes[ROOT_IDX] = VitterNode(
    parent: -1'i32,
    left: -1'i32,
    right: -1'i32,
    symbol: SYM_NYT,
    weight: 0'u32,
    isLeaf: true
  )
  t.blockCount = 1'i32
  t.blocks[0] = WeightBlock(
    weight: 0'u32,
    isInternal: false,
    firstSlot: ROOT_IDX,
    lastSlot: ROOT_IDX
  )
  t.nodeBlock[ROOT_IDX] = 0'i32
  t.swapCount = 0'u32
  t.slideCount = 0'u32
  t.spawnCount = 0'u32

proc rebuildBlockLeaders*(t: var VitterTree) =
  # Maintain weight-block leader pointers for all active slots [nyt .. ROOT_IDX]
  var i = t.nyt
  var bIdx = 0'i32
  while i <= ROOT_IDX:
    let w = t.nodes[i].weight
    let isInt = not t.nodes[i].isLeaf
    let startSlot = i
    var last = i
    while last + 1'i32 <= ROOT_IDX and
          t.nodes[last + 1'i32].weight == w and
          (not t.nodes[last + 1'i32].isLeaf) == isInt:
      inc last
    t.blocks[bIdx] = WeightBlock(
      weight: w,
      isInternal: isInt,
      firstSlot: startSlot,
      lastSlot: last
    )
    for k in startSlot .. last:
      t.blockLeader[k] = last
      t.nodeBlock[k] = bIdx
    inc bIdx
    i = last + 1'i32
  t.blockCount = bIdx

proc swapSlots(t: var VitterTree, a: int32, b: int32) =
  if a == b:
    return
  inc t.swapCount

  let pa = t.nodes[a].parent
  let pb = t.nodes[b].parent

  let nodeA = t.nodes[a]
  let nodeB = t.nodes[b]

  # Swap node payloads while keeping slot parents fixed (parents point to slot indices)
  t.nodes[a].left = nodeB.left
  t.nodes[a].right = nodeB.right
  t.nodes[a].symbol = nodeB.symbol
  t.nodes[a].weight = nodeB.weight
  t.nodes[a].isLeaf = nodeB.isLeaf
  t.nodes[a].parent = pa

  t.nodes[b].left = nodeA.left
  t.nodes[b].right = nodeA.right
  t.nodes[b].symbol = nodeA.symbol
  t.nodes[b].weight = nodeA.weight
  t.nodes[b].isLeaf = nodeA.isLeaf
  t.nodes[b].parent = pb

  # Re-anchor children of moved subtrees to their new slot indices
  if not t.nodes[a].isLeaf:
    if t.nodes[a].left >= 0'i32: t.nodes[t.nodes[a].left].parent = a
    if t.nodes[a].right >= 0'i32: t.nodes[t.nodes[a].right].parent = a
  elif t.nodes[a].symbol >= 0'i32:
    t.symNode[t.nodes[a].symbol] = a
  elif t.nodes[a].symbol == SYM_NYT:
    t.nyt = a

  if not t.nodes[b].isLeaf:
    if t.nodes[b].left >= 0'i32: t.nodes[t.nodes[b].left].parent = b
    if t.nodes[b].right >= 0'i32: t.nodes[t.nodes[b].right].parent = b
  elif t.nodes[b].symbol >= 0'i32:
    t.symNode[t.nodes[b].symbol] = b
  elif t.nodes[b].symbol == SYM_NYT:
    t.nyt = b

proc findBlockLeaderAfter*(t: VitterTree, p: int32, wt: uint32, isInt: bool): int32 {.inline.} =
  let k = p + 1'i32
  if k <= ROOT_IDX and t.nodes[k].weight == wt and (not t.nodes[k].isLeaf) == isInt:
    result = t.blockLeader[k]
  else:
    result = -1'i32

proc slideAndIncrement(t: var VitterTree, pStart: int32): int32 =
  var p = pStart
  let wt = t.nodes[p].weight
  let pWasLeaf = t.nodes[p].isLeaf

  if pWasLeaf:
    # 1. Swap leaf p with leader of leaf block of same weight (if not own parent)
    let leafLeader = t.blockLeader[p]
    if leafLeader > p and leafLeader != t.nodes[p].parent:
      t.swapSlots(p, leafLeader)
      p = leafLeader

    # 2. Slide p past internal block of weight wt (unless parent[p] is in that block)
    let intLeader = t.findBlockLeaderAfter(p, wt, true)
    if intLeader > p and t.nodes[p].parent != intLeader:
      inc t.slideCount
      t.swapSlots(p, intLeader)
      p = intLeader

    if t.nodes[p].weight < MAX_WEIGHT:
      inc t.nodes[p].weight
    t.rebuildBlockLeaders()
    result = t.nodes[p].parent
  else:
    # Internal node: swap with leader of internal(wt), then slide past leaves(wt + 1)
    let intLeader = t.blockLeader[p]
    if intLeader > p and intLeader != t.nodes[p].parent:
      t.swapSlots(p, intLeader)
      p = intLeader

    let oldParent = t.nodes[p].parent
    let nextLeafLeader = t.findBlockLeaderAfter(p, wt + 1'u32, false)
    if nextLeafLeader > p and nextLeafLeader != oldParent:
      inc t.slideCount
      t.swapSlots(p, nextLeafLeader)
      p = nextLeafLeader

    if t.nodes[p].weight < MAX_WEIGHT:
      inc t.nodes[p].weight
    t.rebuildBlockLeaders()
    result = oldParent

proc updateVitter*(t: var VitterTree, sym: uint8) =
  var q = t.symNode[int32(sym)]
  if q < 0'i32:
    # Spawn new leaf + new NYT from current NYT
    inc t.spawnCount
    let oldNyt = t.nyt
    let newLeaf = oldNyt - 1'i32
    let newNyt = oldNyt - 2'i32
    t.nyt = newNyt

    t.nodes[oldNyt].isLeaf = false
    t.nodes[oldNyt].symbol = SYM_INTERNAL
    t.nodes[oldNyt].left = newNyt
    t.nodes[oldNyt].right = newLeaf

    t.nodes[newNyt] = VitterNode(
      parent: oldNyt,
      left: -1'i32,
      right: -1'i32,
      symbol: SYM_NYT,
      weight: 0'u32,
      isLeaf: true
    )
    t.nodes[newLeaf] = VitterNode(
      parent: oldNyt,
      left: -1'i32,
      right: -1'i32,
      symbol: int32(sym),
      weight: 0'u32,
      isLeaf: true
    )
    t.symNode[int32(sym)] = newLeaf

    if oldNyt == ROOT_IDX:
      t.nodes[newLeaf].weight = 1'u32
      t.nodes[oldNyt].weight = 1'u32
      t.rebuildBlockLeaders()
      return

    t.rebuildBlockLeaders()
    q = t.slideAndIncrement(oldNyt)
    t.nodes[newLeaf].weight = 1'u32
    t.rebuildBlockLeaders()

  while q >= 0'i32:
    q = t.slideAndIncrement(q)

proc verifySiblingProperty*(t: VitterTree) =
  var i = t.nyt
  while i < ROOT_IDX:
    let cur = t.nodes[i]
    let nxt = t.nodes[i + 1'i32]
    if cur.weight > nxt.weight:
      wasmTrap()
    if cur.weight == nxt.weight and (not cur.isLeaf) and nxt.isLeaf:
      wasmTrap()
    inc i

  var j = t.nyt
  while j <= ROOT_IDX:
    let n = t.nodes[j]
    if not n.isLeaf:
      if n.left < 0'i32 or n.right < 0'i32:
        wasmTrap()
      if t.nodes[n.left].parent != j or t.nodes[n.right].parent != j:
        wasmTrap()
      if n.weight != t.nodes[n.left].weight + t.nodes[n.right].weight:
        wasmTrap()
    inc j

proc encodeSymbol*(t: var VitterTree, w: var BitWriter, sym: uint8) =
  var path: array[ALPHABET_SIZE + 2, uint8]
  var pathLen = 0'i32

  var cur = t.symNode[int32(sym)]
  let isNew = cur < 0'i32
  if isNew:
    cur = t.nyt

  while cur != ROOT_IDX:
    let p = t.nodes[cur].parent
    if t.nodes[p].right == cur:
      path[pathLen] = 1'u8
    else:
      path[pathLen] = 0'u8
    inc pathLen
    cur = p

  for k in countdown(pathLen - 1, 0):
    w.writeBit(uint32(path[k]))

  if isNew:
    w.writeByteBits(sym)

  t.updateVitter(sym)

proc decodeSymbol*(t: var VitterTree, r: var BitReader, buf: openArray[uint8]): uint8 =
  var cur = ROOT_IDX
  while not t.nodes[cur].isLeaf:
    let bit = r.readBit(buf)
    if bit == 0'u32:
      cur = t.nodes[cur].left
    else:
      cur = t.nodes[cur].right

  var sym: uint8
  if t.nodes[cur].symbol == SYM_NYT:
    sym = r.readByteBits(buf)
  else:
    sym = uint8(t.nodes[cur].symbol)

  t.updateVitter(sym)
  result = sym
