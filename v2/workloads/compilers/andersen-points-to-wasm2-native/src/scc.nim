{.push checks: off.}

import bitset
import constraints

type
  UFState* = object
    parent*: array[MAX_VARS, uint32]
    rank*: array[MAX_VARS, uint8]
    pts*: array[MAX_VARS, SparseBitset]
    collapsedCount*: uint32

var gUf*: UFState

proc ufInit*(nVars: uint32) =
  gUf.collapsedCount = 0
  for i in 0'u32 ..< nVars:
    gUf.parent[i] = i
    gUf.rank[i] = 0
    sbInit(gUf.pts[i])

proc findRep*(xIn: uint32): uint32 =
  var x = xIn
  while gUf.parent[x] != x:
    gUf.parent[x] = gUf.parent[gUf.parent[x]]
    x = gUf.parent[x]
  x

proc moveAndDeduplicateEdges(fromV, toV: uint32) =
  # Merge outgoing Copy edges
  var e = gSys.headCopy[fromV]
  gSys.headCopy[fromV] = -1
  while e >= 0:
    let nxt = gSys.edges[e].next
    let t = findRep(gSys.edges[e].target)
    if t != toV:
      discard addCopyEdge(toV, t)
    e = nxt

  # Merge outgoing GEP edges
  e = gSys.headGep[fromV]
  gSys.headGep[fromV] = -1
  while e >= 0:
    let nxt = gSys.edges[e].next
    gSys.edges[e].target = findRep(gSys.edges[e].target)
    gSys.edges[e].next = gSys.headGep[toV]
    gSys.headGep[toV] = e
    e = nxt

  # Merge complex (Load/Store/Call) edges
  e = gSys.headComplex[fromV]
  gSys.headComplex[fromV] = -1
  while e >= 0:
    let nxt = gSys.edges[e].next
    gSys.edges[e].next = gSys.headComplex[toV]
    gSys.headComplex[toV] = e
    e = nxt

proc collapsePair*(aIn, bIn: uint32): uint32 =
  var ra = findRep(aIn)
  var rb = findRep(bIn)
  if ra == rb: return ra
  if gUf.rank[ra] < gUf.rank[rb]:
    let tmp = ra
    ra = rb
    rb = tmp
  gUf.parent[rb] = ra
  if gUf.rank[ra] == gUf.rank[rb]:
    gUf.rank[ra] += 1
  discard sbUnion(gUf.pts[ra], gUf.pts[rb])
  sbFree(gUf.pts[rb])
  moveAndDeduplicateEdges(rb, ra)
  gUf.collapsedCount += 1
  ra

# Tarjan SCC finder over the active copy-edge graph
var
  tIndex: array[MAX_VARS, int32]
  tLow: array[MAX_VARS, int32]
  tOnStack: array[MAX_VARS, uint8]
  tStack: array[MAX_VARS, uint32]
  tSp: int32
  tCurIdx: int32

  # Iterative Tarjan frames
  fNode: array[MAX_VARS, uint32]
  fEdge: array[MAX_VARS, int32]
  fSp: int32

proc tarjanCollapseCopyCycles*(nVars: uint32, enqueueFn: proc(v: uint32) {.nimcall.}): uint32 =
  for i in 0 ..< int(nVars):
    tIndex[i] = -1
    tLow[i] = -1
    tOnStack[i] = 0
  tSp = 0
  tCurIdx = 0
  var collapsedHere = 0'u32

  for root in 0'u32 ..< nVars:
    let r = findRep(root)
    if r != root or tIndex[r] != -1:
      continue

    fSp = 0
    tIndex[r] = tCurIdx
    tLow[r] = tCurIdx
    tCurIdx += 1
    tStack[tSp] = r
    tSp += 1
    tOnStack[r] = 1
    fNode[0] = r
    fEdge[0] = gSys.headCopy[r]
    fSp = 1

    while fSp > 0:
      let u = fNode[fSp - 1]
      let ei = fEdge[fSp - 1]
      if ei >= 0:
        fEdge[fSp - 1] = gSys.edges[ei].next
        let w = findRep(gSys.edges[ei].target)
        if w == u: continue
        if tIndex[w] == -1:
          tIndex[w] = tCurIdx
          tLow[w] = tCurIdx
          tCurIdx += 1
          tStack[tSp] = w
          tSp += 1
          tOnStack[w] = 1
          fNode[fSp] = w
          fEdge[fSp] = gSys.headCopy[w]
          fSp += 1
        elif tOnStack[w] != 0:
          if tIndex[w] < tLow[u]:
            tLow[u] = tIndex[w]
      else:
        fSp -= 1
        if fSp > 0:
          let parent = fNode[fSp - 1]
          if tLow[u] < tLow[parent]:
            tLow[parent] = tLow[u]

        if tLow[u] == tIndex[u]:
          # Pop SCC
          var members: array[MAX_VARS, uint32]
          var mCnt = 0'i32
          while true:
            tSp -= 1
            let m = tStack[tSp]
            tOnStack[m] = 0
            members[mCnt] = m
            mCnt += 1
            if m == u: break
          if mCnt > 1:
            var rep = members[0]
            for k in 1 ..< mCnt:
              rep = collapsePair(rep, members[k])
              collapsedHere += 1
            enqueueFn(rep)
  collapsedHere

# Bounded Lazy Cycle Detection (Hardekopf & Lin):
# When copy edge u -> v finds pts(u) == pts(v), check if v can reach u in copy graph.
var
  lcdMark: array[MAX_VARS, uint32]
  lcdEpoch: uint32 = 1
  lcdQueue: array[MAX_VARS, uint32]
  lcdParent: array[MAX_VARS, uint32]

proc tryLazyCycleCollapse*(u, v: uint32, enqueueFn: proc(x: uint32) {.nimcall.}): bool =
  lcdEpoch += 1
  let epoch = lcdEpoch
  var head = 0'i32
  var tail = 0'i32
  lcdQueue[tail] = v
  lcdParent[v] = v
  lcdMark[v] = epoch
  tail += 1

  var found = false
  var steps = 0'i32
  while head < tail and steps < 96:
    let cur = lcdQueue[head]
    head += 1
    steps += 1
    var e = gSys.headCopy[cur]
    while e >= 0:
      let nxt = findRep(gSys.edges[e].target)
      if nxt == u:
        lcdParent[u] = cur
        found = true
        break
      if lcdMark[nxt] != epoch and tail < int32(MAX_VARS):
        lcdMark[nxt] = epoch
        lcdParent[nxt] = cur
        lcdQueue[tail] = nxt
        tail += 1
      e = gSys.edges[e].next
    if found: break

  if not found:
    return false

  # Walk back from u via lcdParent to v, collapsing the entire detected cycle
  var rep = u
  var cur = lcdParent[u]
  var guard = 0'i32
  while cur != v and guard < 96:
    let nxt = lcdParent[cur]
    rep = collapsePair(rep, cur)
    cur = nxt
    guard += 1
  rep = collapsePair(rep, v)
  enqueueFn(rep)
  true
