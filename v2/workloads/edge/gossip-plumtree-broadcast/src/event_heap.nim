import types

proc evLess*(a, b: SimEvent): bool {.inline.} =
  if a.tick != b.tick:
    return a.tick < b.tick
  return a.seqId < b.seqId

proc heapReset*(sim: var PlumtreeSim) =
  sim.heapLen = 0
  sim.nextSeq = 1'u32

proc heapPush*(sim: var PlumtreeSim, evIn: SimEvent) =
  if sim.heapLen >= MaxEvents:
    return
  var ev = evIn
  ev.seqId = sim.nextSeq
  inc sim.nextSeq
  var i = sim.heapLen
  inc sim.heapLen
  sim.heap[i] = ev
  while i > 0:
    let p = (i - 1) shr 1
    if evLess(sim.heap[i], sim.heap[p]):
      let tmp = sim.heap[p]
      sim.heap[p] = sim.heap[i]
      sim.heap[i] = tmp
      i = p
    else:
      break

proc heapPop*(sim: var PlumtreeSim, outEv: var SimEvent): bool =
  if sim.heapLen <= 0:
    return false
  outEv = sim.heap[0]
  dec sim.heapLen
  if sim.heapLen > 0:
    sim.heap[0] = sim.heap[sim.heapLen]
    var i: int32 = 0
    while true:
      let l = (i shl 1) + 1
      let r = l + 1
      var smallest = i
      if l < sim.heapLen and evLess(sim.heap[l], sim.heap[smallest]):
        smallest = l
      if r < sim.heapLen and evLess(sim.heap[r], sim.heap[smallest]):
        smallest = r
      if smallest == i:
        break
      let tmp = sim.heap[i]
      sim.heap[i] = sim.heap[smallest]
      sim.heap[smallest] = tmp
      i = smallest
  return true
