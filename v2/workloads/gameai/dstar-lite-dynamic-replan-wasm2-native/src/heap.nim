import types

type
  IndexedMinHeap* = object
    nodes*: seq[int32]
    keys*: seq[Key]
    pos*: seq[int32]

proc initIndexedMinHeap*(numCells: int): IndexedMinHeap =
  result.nodes = newSeqOfCap[int32](512)
  result.keys = newSeq[Key](numCells)
  result.pos = newSeq[int32](numCells)
  for i in 0 ..< numCells:
    result.pos[i] = -1

proc len*(h: IndexedMinHeap): int {.inline.} =
  h.nodes.len

proc contains*(h: IndexedMinHeap; cell: int32): bool {.inline.} =
  h.pos[cell] >= 0

proc swapAt(h: var IndexedMinHeap; i, j: int32) {.inline.} =
  let u = h.nodes[i]
  let v = h.nodes[j]
  h.nodes[i] = v
  h.nodes[j] = u
  h.pos[v] = i
  h.pos[u] = j

proc siftUp(h: var IndexedMinHeap; idx: int32) =
  var i = idx
  while i > 0:
    let p = (i - 1) shr 1
    if h.keys[h.nodes[i]] < h.keys[h.nodes[p]]:
      h.swapAt(i, p)
      i = p
    else:
      break

proc siftDown(h: var IndexedMinHeap; idx: int32) =
  var i = idx
  let n = int32(h.nodes.len)
  while true:
    let l = (i shl 1) + 1
    if l >= n:
      break
    var best = l
    let r = l + 1
    if r < n and h.keys[h.nodes[r]] < h.keys[h.nodes[l]]:
      best = r
    if h.keys[h.nodes[best]] < h.keys[h.nodes[i]]:
      h.swapAt(i, best)
      i = best
    else:
      break

proc topKey*(h: IndexedMinHeap): Key {.inline.} =
  if h.nodes.len == 0:
    return Key(k1: INF_COST, k2: INF_COST)
  return h.keys[h.nodes[0]]

proc pushOrUpdate*(h: var IndexedMinHeap; cell: int32; key: Key) =
  let p = h.pos[cell]
  if p < 0:
    let idx = int32(h.nodes.len)
    h.nodes.add(cell)
    h.keys[cell] = key
    h.pos[cell] = idx
    h.siftUp(idx)
  else:
    let old = h.keys[cell]
    h.keys[cell] = key
    if key < old:
      h.siftUp(p)
    else:
      h.siftDown(p)

proc remove*(h: var IndexedMinHeap; cell: int32) =
  let p = h.pos[cell]
  if p < 0:
    return
  let lastIdx = int32(h.nodes.len - 1)
  if p != lastIdx:
    let lastNode = h.nodes[lastIdx]
    h.nodes[p] = lastNode
    h.pos[lastNode] = p
    h.nodes.setLen(lastIdx)
    h.pos[cell] = -1
    h.siftUp(p)
    h.siftDown(h.pos[lastNode])
  else:
    h.nodes.setLen(lastIdx)
    h.pos[cell] = -1

proc popMin*(h: var IndexedMinHeap): int32 =
  result = h.nodes[0]
  let lastIdx = int32(h.nodes.len - 1)
  if lastIdx > 0:
    let lastNode = h.nodes[lastIdx]
    h.nodes[0] = lastNode
    h.pos[lastNode] = 0
    h.nodes.setLen(lastIdx)
    h.pos[result] = -1
    h.siftDown(0)
  else:
    h.nodes.setLen(0)
    h.pos[result] = -1
