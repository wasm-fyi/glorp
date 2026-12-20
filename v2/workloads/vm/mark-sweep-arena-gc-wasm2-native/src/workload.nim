{.push checks: off.}

import arena
import gc

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

# Build a doubly-linked circular ring of `n` pair-nodes (slot0=next, slot1=prev, slot2=tag)
proc buildCyclicRing(g: var MarkSweepGC, n: uint32, tagBase: uint32): uint32 =
  let saved = g.numRoots
  var first = 0'u32
  var prev = 0'u32
  for i in 0'u32 ..< n:
    let node = g.allocObj(OK_TUPLE, 3'u32, tagBase + i)
    if node == 0'u32:
      g.popRoots(saved)
      return 0'u32
    discard g.pushRoot(node)
    g.arena.setSlot(node, 2'u32, makeIntVal(int32(tagBase + i)))
    if first == 0'u32:
      first = node
    else:
      g.arena.setSlot(prev, 0'u32, node)
      g.arena.setSlot(node, 1'u32, prev)
    prev = node
  if first != 0'u32 and prev != 0'u32:
    g.arena.setSlot(prev, 0'u32, first)
    g.arena.setSlot(first, 1'u32, prev)
  g.popRoots(saved)
  first

# Build a binary tree of depth `d` with parent back-pointers (cyclic DAG!)
proc buildBackPtrTree(g: var MarkSweepGC, depth: uint32, parent: uint32, id: uint32): uint32 =
  let node = g.allocObj(OK_TUPLE, 4'u32, id) # slot0=left, slot1=right, slot2=parent, slot3=val
  if node == 0'u32: return 0'u32
  let saved = g.numRoots
  discard g.pushRoot(node)
  g.arena.setSlot(node, 2'u32, parent)
  g.arena.setSlot(node, 3'u32, makeIntVal(int32(id)))
  if depth > 0'u32:
    let left = g.buildBackPtrTree(depth - 1'u32, node, id * 2'u32 + 1'u32)
    g.arena.setSlot(node, 0'u32, left)
    let right = g.buildBackPtrTree(depth - 1'u32, node, id * 2'u32 + 2'u32)
    g.arena.setSlot(node, 1'u32, right)
  g.popRoots(saved)
  node

proc verifyCyclicRing(a: Arena, head: uint32, n: uint32, tagBase: uint32): bool =
  var cur = head
  for i in 0'u32 ..< n:
    if not isPtrVal(cur) or a.getMagic(cur) != ALLOC_MAGIC: return false
    if a.getAux(cur) != tagBase + i: return false
    let nextN = a.getSlot(cur, 0'u32)
    if not isPtrVal(nextN) or a.getSlot(nextN, 1'u32) != cur: return false
    cur = nextN
  cur == head

proc hashTree(a: Arena, root: uint32, depthLimit: uint32, h: uint64): uint64 =
  if not isPtrVal(root) or depthLimit == 0'u32: return h
  if a.getMagic(root) != ALLOC_MAGIC: return 0'u64
  var acc = fnv1a64U64(h, uint64(a.getAux(root)))
  acc = fnv1a64U64(acc, uint64(getIntVal(a.getSlot(root, 3'u32))))
  acc = hashTree(a, a.getSlot(root, 0'u32), depthLimit - 1'u32, acc)
  acc = hashTree(a, a.getSlot(root, 1'u32), depthLimit - 1'u32, acc)
  acc

proc runCyclePreservationTest*(g: var MarkSweepGC): uint64 =
  g.init(4'u32)

  # 1. Create a live doubly-linked ring (24 nodes) kept in root[0]
  let liveRing = g.buildCyclicRing(24'u32, 100'u32)
  if liveRing == 0'u32: return 0'u64
  discard g.pushRoot(liveRing)

  # 2. Create 16 unreachable cyclic rings (32 nodes each = 512 garbage nodes)
  for k in 0'u32 ..< 16'u32:
    let deadRing = g.buildCyclicRing(32'u32, 1000'u32 + k * 50'u32)
    if deadRing == 0'u32: return 0'u64

  # 3. Also build a rooted depth-6 back-pointer tree (127 live nodes, triggers gray stack overflow since grayCap=64!)
  let liveTree = g.buildBackPtrTree(6'u32, VAL_NIL, 1'u32)
  if liveTree == 0'u32: return 0'u64
  discard g.pushRoot(liveTree)

  g.collect()

  # Verify exact live count = 24 + 127 = 151, swept count = 512, and gray overflow fallback worked!
  if g.lastLiveCount != 151'u32: return 0'u64
  if g.lastSweptCount != 512'u32: return 0'u64
  if g.overflowCount == 0'u32: return 0'u64
  if not verifyCyclicRing(g.arena, liveRing, 24'u32, 100'u32): return 0'u64

  var h = 14695981039346656037'u64
  h = hashTree(g.arena, liveTree, 10'u32, h)
  h = fnv1a64U64(h, uint64(g.lastLiveCount))
  h = fnv1a64U64(h, uint64(g.lastSweptCount))
  h = fnv1a64U64(h, uint64(g.overflowCount))
  h

proc runMultiClassChurn*(g: var MarkSweepGC): uint64 =
  g.init(256'u32)
  var rng = 0xCAFEBABE12345678'u64

  # Maintain 16 root slots holding mixed-size-class closures, arrays, pairs, and cyclic graphs
  var rootSlots: array[16, uint32]
  for i in 0 ..< 16:
    rootSlots[i] = g.pushRoot(VAL_NIL)

  var h = 0x517CC1B727220A95'u64
  for round in 0'u32 ..< 28'u32:
    # Build varied size-class objects: arrays (20..50 slots), closures (6 slots), pairs (2 slots)
    for k in 0'u32 ..< 48'u32:
      let r = splitmix64(rng)
      let kind = uint32(r and 3'u64)
      let nslots =
        if kind == OK_ARRAY: 18'u32 + uint32((r shr 4) mod 36'u64)
        elif kind == OK_CLOSURE: 6'u32
        elif kind == OK_TUPLE: 4'u32 + uint32((r shr 8) mod 8'u64)
        else: 2'u32
      let obj = g.allocObj(kind, nslots, round * 100'u32 + k)
      if obj == 0'u32: return 0'u64
      let slotIdx = uint32((r shr 16) and 15'u64)
      let oldRoot = g.roots[rootSlots[slotIdx]]
      # Wire new object to old root and some sibling slots to form a cyclic/DAG graph
      if nslots >= 1'u32:
        g.arena.setSlot(obj, 0'u32, oldRoot)
      if nslots >= 2'u32:
        let sib = g.roots[rootSlots[(slotIdx + 5'u32) and 15'u32]]
        g.arena.setSlot(obj, 1'u32, sib)
      for s in 2'u32 ..< nslots:
        if (s and 3'u32) == 0'u32:
          g.arena.setSlot(obj, s, obj) # self back-edge!
        else:
          g.arena.setSlot(obj, s, makeIntVal(int32((r shr (s and 31'u32)) and 0x7FFF'u64)))
      # Replace root half the time, drop half as transient garbage!
      if (k and 1'u32) == 0'u32:
        g.roots[rootSlots[slotIdx]] = obj

    # Periodically sever deep tails on 4 root slots to create collectible cycles
    for j in 0'u32 ..< 4'u32:
      let idx = (round + j * 3'u32) and 15'u32
      let cur = g.roots[rootSlots[idx]]
      if isPtrVal(cur) and g.arena.getNumSlots(cur) >= 2'u32:
        g.arena.setSlot(cur, 0'u32, VAL_NIL)

    if (round mod 3'u32) == 2'u32:
      g.collect()
      # Verify every active root is valid & BLACK->WHITE reset!
      for i in 0 ..< 16:
        let rt = g.roots[rootSlots[i]]
        if isPtrVal(rt):
          if g.arena.getMagic(rt) != ALLOC_MAGIC: return 0'u64
          if g.arena.getColor(rt) != CLR_WHITE: return 0'u64
      h = fnv1a64U64(h, uint64(g.lastLiveCount))
      h = fnv1a64U64(h, uint64(g.lastSweptCount))

  g.collect()
  if g.gcCycles < 9'u32 or g.totalSweptCount == 0'u64: return 0'u64
  h = fnv1a64U64(h, uint64(g.gcCycles))
  h = fnv1a64U64(h, g.arena.totalAllocs)
  h = fnv1a64U64(h, g.totalSweptCount)
  h = fnv1a64U64(h, g.totalSweptBytes)
  h
