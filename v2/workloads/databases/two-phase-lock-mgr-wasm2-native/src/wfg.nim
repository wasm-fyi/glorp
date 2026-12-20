{.push checks: off.}

const
  MAX_TXS* = 128

type
  DfsColor* = enum
    dcWhite = 0
    dcGray = 1
    dcBlack = 2

  WaitForGraph* = object
    # Bitmask adjacency: adjLo[u] covers tx 0..63, adjHi[u] covers tx 64..127
    adjLo*: array[MAX_TXS, uint64]
    adjHi*: array[MAX_TXS, uint64]
    active*: array[MAX_TXS, bool]
    heldCount*: array[MAX_TXS, uint16]
    startOrder*: array[MAX_TXS, uint32]
    color*: array[MAX_TXS, DfsColor]
    stack*: array[MAX_TXS, int32]
    stackLen*: int32

proc initWfg*(w: var WaitForGraph) =
  for i in 0 ..< MAX_TXS:
    w.adjLo[i] = 0'u64
    w.adjHi[i] = 0'u64
    w.active[i] = false
    w.heldCount[i] = 0'u16
    w.startOrder[i] = 0'u32
    w.color[i] = dcWhite
  w.stackLen = 0'i32

proc clearEdges*(w: var WaitForGraph) =
  for i in 0 ..< MAX_TXS:
    w.adjLo[i] = 0'u64
    w.adjHi[i] = 0'u64

proc addWaitEdge*(w: var WaitForGraph, waiter, holder: int32) {.inline.} =
  if waiter == holder or waiter < 0'i32 or holder < 0'i32 or waiter >= int32(MAX_TXS) or holder >= int32(MAX_TXS):
    return
  if holder < 64'i32:
    w.adjLo[waiter] = w.adjLo[waiter] or (1'u64 shl uint64(holder))
  else:
    w.adjHi[waiter] = w.adjHi[waiter] or (1'u64 shl uint64(holder - 64'i32))

proc hasEdge(w: WaitForGraph, u, v: int32): bool {.inline.} =
  if v < 64'i32:
    (w.adjLo[u] and (1'u64 shl uint64(v))) != 0'u64
  else:
    (w.adjHi[u] and (1'u64 shl uint64(v - 64'i32))) != 0'u64

proc pickCycleVictim(w: WaitForGraph, cycleStartNode: int32): int32 =
  # Pick youngest transaction (highest startOrder, tie-break fewest held locks) in the cycle
  var pos = w.stackLen - 1'i32
  while pos >= 0'i32 and w.stack[pos] != cycleStartNode:
    pos -= 1'i32
  if pos < 0'i32:
    return cycleStartNode
  var victim = w.stack[pos]
  for i in pos + 1'i32 ..< w.stackLen:
    let cand = w.stack[i]
    if w.startOrder[cand] > w.startOrder[victim] or
       (w.startOrder[cand] == w.startOrder[victim] and w.heldCount[cand] < w.heldCount[victim]):
      victim = cand
  victim

proc dfsVisit(w: var WaitForGraph, u: int32, outVictim: var int32): bool =
  w.color[u] = dcGray
  w.stack[w.stackLen] = u
  w.stackLen += 1'i32

  for v in 0'i32 ..< int32(MAX_TXS):
    if not w.active[v] or not hasEdge(w, u, v):
      continue
    if w.color[v] == dcGray:
      outVictim = pickCycleVictim(w, v)
      return true
    if w.color[v] == dcWhite:
      if dfsVisit(w, v, outVictim):
        return true

  w.stackLen -= 1'i32
  w.color[u] = dcBlack
  false

# Returns victim txId if a wait-for cycle exists, else -1
proc detectDeadlockCycle*(w: var WaitForGraph): int32 =
  for i in 0 ..< MAX_TXS:
    w.color[i] = dcWhite
  w.stackLen = 0'i32

  var victim = -1'i32
  for i in 0'i32 ..< int32(MAX_TXS):
    if w.active[i] and w.color[i] == dcWhite:
      if dfsVisit(w, i, victim):
        return victim
  -1'i32
