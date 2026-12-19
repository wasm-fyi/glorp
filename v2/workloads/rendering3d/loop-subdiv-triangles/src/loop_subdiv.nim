import halfedge

proc simdOddInterior(v0, v1, opp0, opp1: ptr Vec4): Vec4 {.importc: "simd_odd_interior", header: "simd_vec.h".}
proc simdOddBoundary(v0, v1: ptr Vec4): Vec4 {.importc: "simd_odd_boundary", header: "simd_vec.h".}
proc simdEvenInterior(center, ringSum: ptr Vec4, alpha, beta: float32): Vec4 {.importc: "simd_even_interior", header: "simd_vec.h".}
proc simdLimitNormal(t1, t2: ptr Vec4): Vec4 {.importc: "simd_limit_normal", header: "simd_vec.h".}
proc simdCosSin(angle: float32, outCos, outSin: ptr float32) {.importc: "simd_cos_sin", header: "simd_vec.h".}

const TWO_PI_F = 6.28318530717958647692'f32
const PI_F = 3.14159265358979323846'f32

proc loopBeta(n: int32): float32 {.inline.} =
  if n == 3:
    return 3.0'f32 / 16.0'f32
  if n == 6:
    return 1.0'f32 / 16.0'f32
  var c, s: float32
  simdCosSin(TWO_PI_F / float32(n), addr c, addr s)
  let term = 0.375'f32 + 0.25'f32 * c
  (0.625'f32 - term * term) / float32(n)

proc subdivideLoop*(src, dst: ptr TriMesh) =
  buildAdjacency(src)

  # 1. Even (original) vertices
  dst.numVerts = src.numVerts
  for v in 0 ..< int(src.numVerts):
    let rStart = int(src.ringStart[v])
    let rLen = int(src.ringLen[v])
    if src.isBoundary[v] and rLen >= 2:
      # ringVerts[rStart] and ringVerts[rStart + rLen - 1] are the two boundary neighbors
      let b0 = src.ringVerts[rStart]
      let b1 = src.ringVerts[rStart + rLen - 1]
      let p = src.verts[v]
      let p0 = src.verts[b0]
      let p1 = src.verts[b1]
      dst.verts[v] = v4(
        0.75'f32 * p.x + 0.125'f32 * (p0.x + p1.x),
        0.75'f32 * p.y + 0.125'f32 * (p0.y + p1.y),
        0.75'f32 * p.z + 0.125'f32 * (p0.z + p1.z)
      )
    elif rLen >= 3:
      var ringSum = v4(0.0'f32, 0.0'f32, 0.0'f32)
      for k in 0 ..< rLen:
        let nv = src.ringVerts[rStart + k]
        ringSum = addV(ringSum, src.verts[nv])
      let beta = loopBeta(int32(rLen))
      let alpha = 1.0'f32 - float32(rLen) * beta
      dst.verts[v] = simdEvenInterior(addr src.verts[v], addr ringSum, alpha, beta)
    else:
      dst.verts[v] = src.verts[v]

  # 2. Odd (edge midpoint) vertices
  for ei in 0 ..< int(src.numEdges):
    let e = addr src.edges[ei]
    let nv = dst.numVerts
    inc dst.numVerts
    e.midVert = nv
    if e.t1 < 0:
      dst.verts[nv] = simdOddBoundary(addr src.verts[e.v0], addr src.verts[e.v1])
    else:
      dst.verts[nv] = simdOddInterior(
        addr src.verts[e.v0], addr src.verts[e.v1],
        addr src.verts[e.opp0], addr src.verts[e.opp1]
      )

  # 3. 1-to-4 triangle split preserving CCW winding
  dst.numTris = 0
  for t in 0 ..< int(src.numTris):
    let v0 = src.tris[t][0]
    let v1 = src.tris[t][1]
    let v2 = src.tris[t][2]
    let e0 = src.edges[src.cornerEdge[t * 3 + 0]].midVert
    let e1 = src.edges[src.cornerEdge[t * 3 + 1]].midVert
    let e2 = src.edges[src.cornerEdge[t * 3 + 2]].midVert

    let base = int(dst.numTris)
    dst.tris[base + 0] = [v0, e0, e2]
    dst.tris[base + 1] = [e0, v1, e1]
    dst.tris[base + 2] = [e2, e1, v2]
    dst.tris[base + 3] = [e0, e1, e2]
    dst.numTris += 4

proc computeLimitSurface*(m: ptr TriMesh) =
  buildAdjacency(m)

  for v in 0 ..< int(m.numVerts):
    let rStart = int(m.ringStart[v])
    let rLen = int(m.ringLen[v])
    let p = m.verts[v]

    if m.isBoundary[v] and rLen >= 2:
      let b0 = m.ringVerts[rStart]
      let b1 = m.ringVerts[rStart + rLen - 1]
      let p0 = m.verts[b0]
      let p1 = m.verts[b1]
      m.limitPos[v] = v4(
        (p0.x + 4.0'f32 * p.x + p1.x) / 6.0'f32,
        (p0.y + 4.0'f32 * p.y + p1.y) / 6.0'f32,
        (p0.z + 4.0'f32 * p.z + p1.z) / 6.0'f32
      )
      var tAlong = v4(p1.x - p0.x, p1.y - p0.y, p1.z - p0.z)
      var tAcross = v4(0.0'f32, 0.0'f32, 0.0'f32)
      if rLen == 2:
        # Corner boundary vertex: average inward edge from p
        tAcross = v4(
          0.5'f32 * (p0.x + p1.x) - p.x,
          0.5'f32 * (p0.y + p1.y) - p.y,
          0.5'f32 * (p0.z + p1.z) - p.z
        )
      else:
        let interiorCount = rLen - 2
        for k in 1 ..< (rLen - 1):
          var c, s: float32
          simdCosSin(PI_F * float32(k) / float32(interiorCount + 1), addr c, addr s)
          let q = m.verts[m.ringVerts[rStart + k]]
          tAcross = addV(tAcross, v4(s * (q.x - p.x), s * (q.y - p.y), s * (q.z - p.z)))
      m.limitNorm[v] = simdLimitNormal(addr tAcross, addr tAlong)
    elif rLen >= 3:
      let beta = loopBeta(int32(rLen))
      let chi = 3.0'f32 / (8.0'f32 * beta)
      let invDenom = 1.0'f32 / (chi + float32(rLen))

      var sumR = v4(0.0'f32, 0.0'f32, 0.0'f32)
      var t1 = v4(0.0'f32, 0.0'f32, 0.0'f32)
      var t2 = v4(0.0'f32, 0.0'f32, 0.0'f32)

      for k in 0 ..< rLen:
        let q = m.verts[m.ringVerts[rStart + k]]
        sumR = addV(sumR, q)
        var c, s: float32
        simdCosSin(TWO_PI_F * float32(k) / float32(rLen), addr c, addr s)
        t1 = addV(t1, scaleV(q, c))
        t2 = addV(t2, scaleV(q, s))

      m.limitPos[v] = simdEvenInterior(addr m.verts[v], addr sumR, chi * invDenom, invDenom)
      # Note: ringVerts was collected in CW or CCW? Let's verify sign:
      # In CCW triangle (v, nextV, lastV), curC is (v -> nextV).
      # opp of curC is (nextV -> v) in adjacent triangle, whose next corner (ok+1) is (v -> lastV_of_adj)!
      # That steps CLOCKWISE around v! So cross(t2, t1) gives outward normal!
      m.limitNorm[v] = simdLimitNormal(addr t2, addr t1)
    else:
      m.limitPos[v] = p
      m.limitNorm[v] = v4(0.0'f32, 1.0'f32, 0.0'f32)
