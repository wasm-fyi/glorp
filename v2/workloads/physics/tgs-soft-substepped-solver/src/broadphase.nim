{.push checks: off.}
import world

const
  MAX_PAIRS* = 640

type
  BroadPair* = object
    a*, b*: int32

  Broadphase* = object
    order*: array[MAX_BODIES, int32]
    pairs*: array[MAX_PAIRS, BroadPair]
    pairCount*: int32

proc runBroadphaseSAP*(bp: var Broadphase, w: TgsWorld) =
  let n = w.count
  for i in 0..<n:
    bp.order[i] = i

  # Insertion sort by aabbMinX
  for i in 1..<n:
    let key = bp.order[i]
    let kx = w.aabbMinX[key]
    var j = i - 1
    while j >= 0 and w.aabbMinX[bp.order[j]] > kx:
      bp.order[j + 1] = bp.order[j]
      j -= 1
    bp.order[j + 1] = key

  bp.pairCount = 0
  for i in 0..<n:
    let a = bp.order[i]
    let aMaxX = w.aabbMaxX[a]
    let aMinY = w.aabbMinY[a]
    let aMaxY = w.aabbMaxY[a]
    for j in (i + 1)..<n:
      let b = bp.order[j]
      if w.aabbMinX[b] > aMaxX:
        break
      if w.invMass[a] == 0.0'f32 and w.invMass[b] == 0.0'f32:
        continue
      # Negative groupId disables self-collision inside articulated vehicles/chains
      if w.groupId[a] < 0 and w.groupId[a] == w.groupId[b]:
        continue
      if aMaxY < w.aabbMinY[b] or aMinY > w.aabbMaxY[b]:
        continue
      if bp.pairCount < MAX_PAIRS:
        let lo = if a < b: a else: b
        let hi = if a < b: b else: a
        bp.pairs[bp.pairCount] = BroadPair(a: lo, b: hi)
        bp.pairCount += 1
