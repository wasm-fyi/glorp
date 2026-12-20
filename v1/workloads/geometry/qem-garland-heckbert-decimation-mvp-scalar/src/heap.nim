{.push checks: off.}

import mesh

proc swapHeap(m: var QemMesh, i, j: int32) {.inline.} =
  let ei = m.heap[i]
  let ej = m.heap[j]
  m.heap[i] = ej
  m.heap[j] = ei
  m.edges[ei].heapIdx = j
  m.edges[ej].heapIdx = i

proc siftUp*(m: var QemMesh, idxIn: int32) =
  var idx = idxIn
  while idx > 0:
    let parent = (idx - 1) shr 1
    let ei = m.heap[idx]
    let ep = m.heap[parent]
    if m.edges[ei].cost < m.edges[ep].cost:
      m.swapHeap(idx, parent)
      idx = parent
    else:
      break

proc siftDown*(m: var QemMesh, idxIn: int32) =
  var idx = idxIn
  let n = m.heapSize
  while true:
    let l = idx * 2 + 1
    if l >= n:
      break
    var smallest = l
    let r = l + 1
    if r < n and m.edges[m.heap[r]].cost < m.edges[m.heap[l]].cost:
      smallest = r
    if m.edges[m.heap[smallest]].cost < m.edges[m.heap[idx]].cost:
      m.swapHeap(idx, smallest)
      idx = smallest
    else:
      break

proc heapPush*(m: var QemMesh, eid: int32) =
  let idx = m.heapSize
  m.heapSize += 1
  m.heap[idx] = eid
  m.edges[eid].heapIdx = idx
  m.siftUp(idx)

proc heapPop*(m: var QemMesh): int32 =
  if m.heapSize <= 0:
    return -1
  let top = m.heap[0]
  m.edges[top].heapIdx = -1
  m.heapSize -= 1
  if m.heapSize > 0:
    let last = m.heap[m.heapSize]
    m.heap[0] = last
    m.edges[last].heapIdx = 0
    m.siftDown(0)
  top

proc heapRemove*(m: var QemMesh, eid: int32) =
  let idx = m.edges[eid].heapIdx
  if idx < 0 or idx >= m.heapSize:
    return
  m.edges[eid].heapIdx = -1
  m.heapSize -= 1
  if idx < m.heapSize:
    let last = m.heap[m.heapSize]
    m.heap[idx] = last
    m.edges[last].heapIdx = idx
    m.siftUp(idx)
    m.siftDown(idx)

proc heapUpdate*(m: var QemMesh, eid: int32) =
  let idx = m.edges[eid].heapIdx
  if idx < 0 or idx >= m.heapSize:
    m.heapPush(eid)
  else:
    m.siftUp(idx)
    m.siftDown(idx)
