{.push checks: off.}

import tuple_key

type
  TopNHeap* = object
    items*: seq[RowTuple]
    cap*: int
    spec*: OrderSpec
    pushed*: uint64
    evicted*: uint64

proc initTopNHeap*(capacity: int, spec: OrderSpec): TopNHeap =
  result.items = newSeqOfCap[RowTuple](capacity)
  result.cap = capacity
  result.spec = spec
  result.pushed = 0'u64
  result.evicted = 0'u64

proc siftUp(h: var TopNHeap, startIdx: int) =
  var idx = startIdx
  while idx > 0:
    let parent = (idx - 1) shr 1
    # Max-heap under OrderSpec: parent >= child (worst element sits at index 0)
    if compareTuples(h.items[idx], h.items[parent], h.spec) > 0'i32:
      let tmp = h.items[parent]
      h.items[parent] = h.items[idx]
      h.items[idx] = tmp
      idx = parent
    else:
      break

proc siftDown(h: var TopNHeap, startIdx, heapLen: int) =
  var idx = startIdx
  while true:
    let left = (idx shl 1) + 1
    if left >= heapLen:
      break
    var best = left
    let right = left + 1
    if right < heapLen and compareTuples(h.items[right], h.items[left], h.spec) > 0'i32:
      best = right
    if compareTuples(h.items[best], h.items[idx], h.spec) > 0'i32:
      let tmp = h.items[idx]
      h.items[idx] = h.items[best]
      h.items[best] = tmp
      idx = best
    else:
      break

proc push*(h: var TopNHeap, row: RowTuple) =
  h.pushed += 1'u64
  if h.cap <= 0:
    return
  if h.items.len < h.cap:
    h.items.add(row)
    siftUp(h, h.items.len - 1)
  else:
    # Keep only if strictly better (< 0) than current worst in heap (items[0])
    if compareTuples(row, h.items[0], h.spec) < 0'i32:
      h.items[0] = row
      siftDown(h, 0, h.items.len)
      h.evicted += 1'u64

# Sort kept K elements in ascending OrderSpec order (in-place heapsort)
proc sortAndExtract*(h: var TopNHeap) =
  var endIdx = h.items.len - 1
  while endIdx > 0:
    let tmp = h.items[0]
    h.items[0] = h.items[endIdx]
    h.items[endIdx] = tmp
    siftDown(h, 0, endIdx)
    endIdx -= 1
