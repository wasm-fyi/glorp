import navmesh
import astar

type
  FunnelResult* = object
    waypoints*: seq[Vec2]
    pathLength*: float64
    corridorMidLength*: float64
    valid*: bool

proc shrinkPortal(p: PortalEdge, radius: float64): tuple[left, right: Vec2] =
  if radius <= 0.0:
    return (p.left, p.right)
  let dx = p.right.x - p.left.x
  let dy = p.right.y - p.left.y
  let len = vDist(p.left, p.right)
  if len <= 2.0 * radius + 1e-6:
    let mid = Vec2(x: 0.5 * (p.left.x + p.right.x), y: 0.5 * (p.left.y + p.right.y))
    return (mid, mid)
  let ux = dx / len
  let uy = dy / len
  (
    Vec2(x: p.left.x + ux * radius, y: p.left.y + uy * radius),
    Vec2(x: p.right.x - ux * radius, y: p.right.y - uy * radius)
  )

proc funnelPull*(startPt, goalPt: Vec2, corridor: CorridorResult, agentRadius = 0.0): FunnelResult =
  if not corridor.found:
    return FunnelResult(valid: false)

  # Corridor midpoint polyline length as upper-bound reference
  var midPts = newSeqOfCap[Vec2](corridor.portals.len + 2)
  midPts.add(startPt)
  for p in corridor.portals:
    midPts.add(Vec2(x: 0.5 * (p.left.x + p.right.x), y: 0.5 * (p.left.y + p.right.y)))
  midPts.add(goalPt)
  let midLen = simd_polyline_length(addr midPts[0], cint(midPts.len))

  if corridor.portals.len == 0:
    let pts = @[startPt, goalPt]
    return FunnelResult(
      waypoints: pts,
      pathLength: vDist(startPt, goalPt),
      corridorMidLength: midLen,
      valid: true
    )

  # Build portal sequence [0 .. m]: portal[0] = (start, start), portal[m] = (goal, goal)
  let m = corridor.portals.len + 1
  var pLeft = newSeq[Vec2](m + 1)
  var pRight = newSeq[Vec2](m + 1)
  pLeft[0] = startPt
  pRight[0] = startPt
  for i, p in corridor.portals:
    let (sl, sr) = shrinkPortal(p, agentRadius)
    pLeft[i + 1] = sl
    pRight[i + 1] = sr
  pLeft[m] = goalPt
  pRight[m] = goalPt

  var pts: seq[Vec2]
  pts.add(startPt)

  var portalApex = startPt
  var portalLeft = startPt
  var portalRight = startPt
  var apexIdx = 0
  var leftIdx = 0
  var rightIdx = 0

  var i = 1
  while i <= m:
    let left = pLeft[i]
    let right = pRight[i]

    # Update right vertex (tighten inward = CCW / triArea2(apex, portalRight, right) >= 0)
    if triArea2(portalApex, portalRight, right) >= 0.0:
      if vEqual(portalApex, portalRight) or triArea2(portalApex, portalLeft, right) < 0.0:
        portalRight = right
        rightIdx = i
      else:
        # Right crossed over left: emit portalLeft and restart funnel
        if not vEqual(pts[^1], portalLeft):
          pts.add(portalLeft)
        portalApex = portalLeft
        apexIdx = leftIdx
        portalLeft = portalApex
        portalRight = portalApex
        leftIdx = apexIdx
        rightIdx = apexIdx
        i = apexIdx + 1
        continue

    # Update left vertex (tighten inward = CW / triArea2(apex, portalLeft, left) <= 0)
    if triArea2(portalApex, portalLeft, left) <= 0.0:
      if vEqual(portalApex, portalLeft) or triArea2(portalApex, portalRight, left) > 0.0:
        portalLeft = left
        leftIdx = i
      else:
        # Left crossed over right: emit portalRight and restart funnel
        if not vEqual(pts[^1], portalRight):
          pts.add(portalRight)
        portalApex = portalRight
        apexIdx = rightIdx
        portalLeft = portalApex
        portalRight = portalApex
        leftIdx = apexIdx
        rightIdx = apexIdx
        i = apexIdx + 1
        continue

    i += 1

  if not vEqual(pts[^1], goalPt):
    pts.add(goalPt)

  let plen = simd_polyline_length(addr pts[0], cint(pts.len))
  let valid = vEqual(pts[0], startPt) and vEqual(pts[^1], goalPt) and (plen <= midLen + 1e-6 or agentRadius > 0.0)
  FunnelResult(
    waypoints: pts,
    pathLength: plen,
    corridorMidLength: midLen,
    valid: valid
  )
