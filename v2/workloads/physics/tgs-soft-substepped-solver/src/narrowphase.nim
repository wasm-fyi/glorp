{.push checks: off.}
import math2d, world, broadphase

const
  MAX_MANIFOLDS* = 512
  CACHE_SIZE* = 1024
  CACHE_MASK* = 1023'u32

type
  ManifoldPoint* = object
    pos*: Vec2
    separation*: float32 # negative when penetrating, positive when speculative gap
    featureId*: uint32
    cacheSlot*: int32

  ContactManifold* = object
    bodyA*, bodyB*: int32 # bodyA == -1 for static ground/terrain
    normal*: Vec2         # points from A to B
    friction*: float32
    restitution*: float32
    pointCount*: int32
    pts*: array[2, ManifoldPoint]

  WarmSlot* = object
    key*: uint64
    normalImp*: float32
    tangentImp*: float32
    stamp*: uint32

  Narrowphase* = object
    manifolds*: array[MAX_MANIFOLDS, ContactManifold]
    manifoldCount*: int32
    cache*: array[CACHE_SIZE, WarmSlot]
    stamp*: uint32

proc resetNarrowphase*(np: var Narrowphase) =
  np.manifoldCount = 0
  np.stamp = 1'u32
  for i in 0..<CACHE_SIZE:
    np.cache[i].key = 0'u64
    np.cache[i].normalImp = 0.0'f32
    np.cache[i].tangentImp = 0.0'f32
    np.cache[i].stamp = 0'u32

proc lookupWarmSlot(np: var Narrowphase, a, b: int32, fid: uint32): int32 =
  let key = (uint64(uint32(a + 2)) shl 48) or (uint64(uint32(b + 2)) shl 32) or uint64(fid) or 1'u64
  let h = uint32(mix64(key) and uint64(CACHE_MASK))
  var emptySlot = -1'i32
  var staleSlot = -1'i32
  for probe in 0'u32..<16'u32:
    let idx = int32((h + probe) and CACHE_MASK)
    if np.cache[idx].key == key:
      np.cache[idx].stamp = np.stamp
      return idx
    if np.cache[idx].key == 0'u64 and emptySlot < 0:
      emptySlot = idx
      break
    if np.cache[idx].stamp + 2'u32 < np.stamp and staleSlot < 0:
      staleSlot = idx
  let slot = if emptySlot >= 0: emptySlot elif staleSlot >= 0: staleSlot else: int32(h)
  np.cache[slot] = WarmSlot(key: key, normalImp: 0.0'f32, tangentImp: 0.0'f32, stamp: np.stamp)
  return slot

proc pushManifold(
  np: var Narrowphase,
  a, b: int32,
  normal: Vec2,
  friction, restitution: float32,
  p0: Vec2, sep0: float32, fid0: uint32,
  hasP1: bool, p1: Vec2, sep1: float32, fid1: uint32
) =
  if np.manifoldCount >= MAX_MANIFOLDS: return
  let m = np.manifoldCount
  np.manifoldCount += 1
  np.manifolds[m].bodyA = a
  np.manifolds[m].bodyB = b
  np.manifolds[m].normal = normal
  np.manifolds[m].friction = friction
  np.manifolds[m].restitution = restitution
  np.manifolds[m].pts[0] = ManifoldPoint(
    pos: p0, separation: sep0, featureId: fid0,
    cacheSlot: lookupWarmSlot(np, a, b, fid0)
  )
  if hasP1:
    np.manifolds[m].pointCount = 2
    np.manifolds[m].pts[1] = ManifoldPoint(
      pos: p1, separation: sep1, featureId: fid1,
      cacheSlot: lookupWarmSlot(np, a, b, fid1)
    )
  else:
    np.manifolds[m].pointCount = 1

proc collideCircleCircle(np: var Narrowphase, w: TgsWorld, a, b: int32) =
  let pa = v2(w.posX[a], w.posY[a])
  let pb = v2(w.posX[b], w.posY[b])
  let d = pb - pa
  let rSum = w.radius[a] + w.radius[b]
  let dist2 = lenSq(d)
  if dist2 > (rSum + 0.02'f32) * (rSum + 0.02'f32):
    return
  let dist = sqrt32(dist2)
  let n = if dist > 1e-6'f32: d * (1.0'f32 / dist) else: v2(0.0'f32, 1.0'f32)
  let sep = dist - rSum
  let cp = pa + n * (w.radius[a] + 0.5'f32 * sep)
  let mu = sqrt32(w.friction[a] * w.friction[b])
  let rest = max32(w.restitution[a], w.restitution[b])
  pushManifold(np, a, b, n, mu, rest, cp, sep, 0x100'u32, false, cp, 0.0'f32, 0'u32)

proc collideBoxCircle(np: var Narrowphase, w: TgsWorld, boxId, cirId: int32, flip: bool) =
  let pb = v2(w.posX[boxId], w.posY[boxId])
  let qb = Rot(c: w.rotC[boxId], s: w.rotS[boxId])
  let pc = v2(w.posX[cirId], w.posY[cirId])
  let hw = w.halfW[boxId]
  let hh = w.halfH[boxId]
  let rad = w.radius[cirId]

  let localC = rotInvMulV(qb, pc - pb)
  let clamped = v2(clamp32(localC.x, -hw, hw), clamp32(localC.y, -hh, hh))
  let diff = localC - clamped
  let d2 = lenSq(diff)
  if d2 > (rad + 0.02'f32) * (rad + 0.02'f32):
    return

  var localN: Vec2
  var sep: float32
  var localPt: Vec2
  if d2 > 1e-10'f32:
    let d = sqrt32(d2)
    localN = diff * (1.0'f32 / d)
    sep = d - rad
    localPt = clamped
  else:
    # Circle center inside box
    let dx = hw - abs32(localC.x)
    let dy = hh - abs32(localC.y)
    if dx < dy:
      localN = if localC.x >= 0.0'f32: v2(1.0'f32, 0.0'f32) else: v2(-1.0'f32, 0.0'f32)
      sep = -(dx + rad)
      localPt = v2(if localC.x >= 0.0'f32: hw else: -hw, localC.y)
    else:
      localN = if localC.y >= 0.0'f32: v2(0.0'f32, 1.0'f32) else: v2(0.0'f32, -1.0'f32)
      sep = -(dy + rad)
      localPt = v2(localC.x, if localC.y >= 0.0'f32: hh else: -hh)

  var n = rotMulV(qb, localN)
  let cp = pb + rotMulV(qb, localPt)
  let mu = sqrt32(w.friction[boxId] * w.friction[cirId])
  let rest = max32(w.restitution[boxId], w.restitution[cirId])
  if flip:
    pushManifold(np, cirId, boxId, -n, mu, rest, cp, sep, 0x200'u32, false, cp, 0.0'f32, 0'u32)
  else:
    pushManifold(np, boxId, cirId, n, mu, rest, cp, sep, 0x200'u32, false, cp, 0.0'f32, 0'u32)

type
  ClipV = object
    p: Vec2
    fid: uint32

proc clipSegment(vIn: array[2, ClipV], n: Vec2, offset: float32, clipId: uint32, vOut: var array[2, ClipV]): int32 =
  var count = 0'i32
  let d0 = dot(n, vIn[0].p) - offset
  let d1 = dot(n, vIn[1].p) - offset
  if d0 <= 0.0'f32:
    vOut[count] = vIn[0]
    count += 1
  if d1 <= 0.0'f32:
    vOut[count] = vIn[1]
    count += 1
  if (d0 * d1) < 0.0'f32 and count < 2:
    let t = d0 / (d0 - d1)
    vOut[count] = ClipV(
      p: vIn[0].p + (vIn[1].p - vIn[0].p) * t,
      fid: (vIn[0].fid shl 4) xor (vIn[1].fid shl 2) xor clipId
    )
    count += 1
  return count

proc collideBoxBox(np: var Narrowphase, w: TgsWorld, a, b: int32) =
  let pa = v2(w.posX[a], w.posY[a])
  let pb = v2(w.posX[b], w.posY[b])
  let qa = Rot(c: w.rotC[a], s: w.rotS[a])
  let qb = Rot(c: w.rotC[b], s: w.rotS[b])
  let ha = v2(w.halfW[a], w.halfH[a])
  let hb = v2(w.halfW[b], w.halfH[b])

  let dp = pb - pa
  let dA = rotInvMulV(qa, dp)
  let dB = rotInvMulV(qb, dp)

  # Relative rotation matrix C = Ra^T * Rb
  let c00 = qa.c * qb.c + qa.s * qb.s
  let c01 = -qa.c * qb.s + qa.s * qb.c
  let c10 = -c01
  let c11 = c00
  let absC00 = abs32(c00) + 1e-6'f32
  let absC01 = abs32(c01) + 1e-6'f32
  let absC10 = abs32(c10) + 1e-6'f32
  let absC11 = abs32(c11) + 1e-6'f32

  let sepAx = abs32(dA.x) - (ha.x + absC00 * hb.x + absC01 * hb.y)
  if sepAx > 0.015'f32: return
  let sepAy = abs32(dA.y) - (ha.y + absC10 * hb.x + absC11 * hb.y)
  if sepAy > 0.015'f32: return

  let sepBx = abs32(dB.x) - (hb.x + absC00 * ha.x + absC10 * ha.y)
  if sepBx > 0.015'f32: return
  let sepBy = abs32(dB.y) - (hb.y + absC01 * ha.x + absC11 * ha.y)
  if sepBy > 0.015'f32: return

  # Choose axis of least penetration (largest separation <= 0.015)
  var bestAxis = 0'i32
  var bestSep = sepAx
  if sepAy > bestSep * 0.99'f32 + 0.001'f32:
    bestSep = sepAy; bestAxis = 1
  if sepBx > bestSep * 0.99'f32 + 0.001'f32:
    bestSep = sepBx; bestAxis = 2
  if sepBy > bestSep * 0.99'f32 + 0.001'f32:
    bestSep = sepBy; bestAxis = 3

  let refIsA = bestAxis < 2
  let refPos = if refIsA: pa else: pb
  let refQ   = if refIsA: qa else: qb
  let refH   = if refIsA: ha else: hb
  let incPos = if refIsA: pb else: pa
  let incQ   = if refIsA: qb else: qa
  let incH   = if refIsA: hb else: ha

  var frontNormal: Vec2
  var sideNormal: Vec2
  var frontOffset: float32
  var sideExt: float32
  if bestAxis == 0:
    let sgn = if dA.x >= 0.0'f32: 1.0'f32 else: -1.0'f32
    frontNormal = v2(refQ.c * sgn, refQ.s * sgn)
    sideNormal = v2(-refQ.s, refQ.c)
    frontOffset = dot(refPos, frontNormal) + refH.x
    sideExt = refH.y
  elif bestAxis == 1:
    let sgn = if dA.y >= 0.0'f32: 1.0'f32 else: -1.0'f32
    frontNormal = v2(-refQ.s * sgn, refQ.c * sgn)
    sideNormal = v2(refQ.c, refQ.s)
    frontOffset = dot(refPos, frontNormal) + refH.y
    sideExt = refH.x
  elif bestAxis == 2:
    let sgn = if dB.x >= 0.0'f32: -1.0'f32 else: 1.0'f32
    frontNormal = v2(refQ.c * sgn, refQ.s * sgn)
    sideNormal = v2(-refQ.s, refQ.c)
    frontOffset = dot(refPos, frontNormal) + refH.x
    sideExt = refH.y
  else:
    let sgn = if dB.y >= 0.0'f32: -1.0'f32 else: 1.0'f32
    frontNormal = v2(-refQ.s * sgn, refQ.c * sgn)
    sideNormal = v2(refQ.c, refQ.s)
    frontOffset = dot(refPos, frontNormal) + refH.y
    sideExt = refH.x

  # Find incident edge on incident box (most anti-parallel face to frontNormal)
  let incLocalN = rotInvMulV(incQ, frontNormal)
  var incEdge: array[2, ClipV]
  let baseFid = uint32(bestAxis) shl 8
  if abs32(incLocalN.x) > abs32(incLocalN.y):
    let sx = if incLocalN.x > 0.0'f32: -incH.x else: incH.x
    incEdge[0] = ClipV(p: incPos + rotMulV(incQ, v2(sx, -incH.y)), fid: baseFid or 1'u32)
    incEdge[1] = ClipV(p: incPos + rotMulV(incQ, v2(sx,  incH.y)), fid: baseFid or 2'u32)
  else:
    let sy = if incLocalN.y > 0.0'f32: -incH.y else: incH.y
    incEdge[0] = ClipV(p: incPos + rotMulV(incQ, v2(-incH.x, sy)), fid: baseFid or 3'u32)
    incEdge[1] = ClipV(p: incPos + rotMulV(incQ, v2( incH.x, sy)), fid: baseFid or 4'u32)

  # Clip incident edge against reference side planes
  let sideOff = dot(refPos, sideNormal)
  var clip1: array[2, ClipV]
  var clip2: array[2, ClipV]
  let n1 = clipSegment(incEdge, -sideNormal, -sideOff + sideExt, 1'u32, clip1)
  if n1 < 2: return
  let n2 = clipSegment(clip1, sideNormal, sideOff + sideExt, 2'u32, clip2)
  if n2 < 2: return

  let worldNormal = if refIsA: frontNormal else: -frontNormal
  let mu = sqrt32(w.friction[a] * w.friction[b])
  let rest = max32(w.restitution[a], w.restitution[b])

  var keptP: array[2, Vec2]
  var keptS: array[2, float32]
  var keptF: array[2, uint32]
  var keptN = 0'i32
  for i in 0..<2:
    let sep = dot(frontNormal, clip2[i].p) - frontOffset
    if sep <= 0.015'f32:
      keptP[keptN] = clip2[i].p - frontNormal * (0.5'f32 * sep)
      keptS[keptN] = sep
      keptF[keptN] = 0x4000'u32 or (clip2[i].fid and 0x3FFF'u32)
      keptN += 1

  if keptN == 1:
    pushManifold(np, a, b, worldNormal, mu, rest, keptP[0], keptS[0], keptF[0], false, keptP[0], 0.0'f32, 0'u32)
  elif keptN == 2:
    pushManifold(np, a, b, worldNormal, mu, rest, keptP[0], keptS[0], keptF[0], true, keptP[1], keptS[1], keptF[1])

proc collideBodySegment(np: var Narrowphase, w: TgsWorld, b: int32, segIdx: int32) =
  if w.invMass[b] <= 0.0'f32: return
  let seg = w.segments[segIdx]
  let segMinX = min32(seg.ax, seg.bx) - 0.05'f32
  let segMaxX = max32(seg.ax, seg.bx) + 0.05'f32
  let segMinY = min32(seg.ay, seg.by) - 0.05'f32
  let segMaxY = max32(seg.ay, seg.by) + 0.05'f32
  if w.aabbMaxX[b] < segMinX or w.aabbMinX[b] > segMaxX: return
  if w.aabbMaxY[b] < segMinY or w.aabbMinY[b] > segMaxY: return

  let n = v2(seg.nx, seg.ny)
  let sa = v2(seg.ax, seg.ay)
  let sb = v2(seg.bx, seg.by)
  let ab = sb - sa
  let abLenSq = lenSq(ab) + 1e-12'f32
  let mu = sqrt32(w.friction[b] * seg.friction)
  let rest = w.restitution[b]

  if w.shapeKind[b] == SHAPE_CIRCLE:
    let pc = v2(w.posX[b], w.posY[b])
    let t = clamp32(dot(pc - sa, ab) / abLenSq, 0.0'f32, 1.0'f32)
    let closest = sa + ab * t
    let d = pc - closest
    let dist = len(d)
    let sep = dist - w.radius[b]
    if sep <= 0.015'f32:
      let cn = if dist > 1e-6'f32: d * (1.0'f32 / dist) else: n
      pushManifold(np, -1, b, cn, mu, rest, closest, sep, 0x8000'u32 or uint32(segIdx), false, closest, 0.0'f32, 0'u32)
  else:
    let pb = v2(w.posX[b], w.posY[b])
    let qb = Rot(c: w.rotC[b], s: w.rotS[b])
    let hw = w.halfW[b]
    let hh = w.halfH[b]
    let corners = [
      pb + rotMulV(qb, v2(-hw, -hh)),
      pb + rotMulV(qb, v2( hw, -hh)),
      pb + rotMulV(qb, v2( hw,  hh)),
      pb + rotMulV(qb, v2(-hw,  hh))
    ]
    var pts: array[2, Vec2]
    var seps: array[2, float32]
    var fids: array[2, uint32]
    var cnt = 0'i32

    for c in 0..<4:
      let p = corners[c]
      let u = dot(p - sa, ab) / abLenSq
      if u < -0.05'f32 or u > 1.05'f32: continue
      let sep = dot(p - sa, n)
      if sep <= 0.015'f32 and sep > -0.8'f32:
        let fid = 0x9000'u32 or (uint32(segIdx) shl 4) or uint32(c)
        if cnt < 2:
          pts[cnt] = p - n * (0.5'f32 * sep)
          seps[cnt] = sep
          fids[cnt] = fid
          cnt += 1
        else:
          # Replace shallower of the two if this corner is deeper
          let idx = if seps[0] > seps[1]: 0 else: 1
          if sep < seps[idx]:
            pts[idx] = p - n * (0.5'f32 * sep)
            seps[idx] = sep
            fids[idx] = fid

    if cnt == 1:
      pushManifold(np, -1, b, n, mu, rest, pts[0], seps[0], fids[0], false, pts[0], 0.0'f32, 0'u32)
    elif cnt == 2:
      pushManifold(np, -1, b, n, mu, rest, pts[0], seps[0], fids[0], true, pts[1], seps[1], fids[1])

proc detectCollisions*(np: var Narrowphase, bp: var Broadphase, w: TgsWorld) =
  np.stamp += 1'u32
  np.manifoldCount = 0

  # 1. Dynamic bodies against terrain segments (ground + slopes)
  for b in 0..<w.count:
    if w.invMass[b] <= 0.0'f32: continue
    for s in 0..<w.segCount:
      collideBodySegment(np, w, b, s)

  # 2. Body-body pairs from SAP broadphase
  runBroadphaseSAP(bp, w)
  for p in 0..<bp.pairCount:
    let a = bp.pairs[p].a
    let b = bp.pairs[p].b
    let ka = w.shapeKind[a]
    let kb = w.shapeKind[b]
    if ka == SHAPE_BOX and kb == SHAPE_BOX:
      collideBoxBox(np, w, a, b)
    elif ka == SHAPE_CIRCLE and kb == SHAPE_CIRCLE:
      collideCircleCircle(np, w, a, b)
    elif ka == SHAPE_BOX and kb == SHAPE_CIRCLE:
      collideBoxCircle(np, w, a, b, false)
    else:
      collideBoxCircle(np, w, b, a, true)
