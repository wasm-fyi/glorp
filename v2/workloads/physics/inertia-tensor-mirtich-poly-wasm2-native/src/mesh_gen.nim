{.push checks: off.}

import mirtich

proc addVert(m: var TriMesh, x, y, z: float64): int32 {.inline.} =
  let id = m.numVerts
  m.verts[id] = [x, y, z]
  m.numVerts += 1
  id

proc addTri(m: var TriMesh, a, b, c: int32) {.inline.} =
  let id = m.numTris
  m.tris[id] = [a, b, c]
  m.numTris += 1

proc buildBoxMesh*(m: var TriMesh, hx, hy, hz: float64) =
  m.numVerts = 0
  m.numTris = 0
  let v0 = addVert(m, -hx, -hy, -hz)
  let v1 = addVert(m,  hx, -hy, -hz)
  let v2 = addVert(m,  hx,  hy, -hz)
  let v3 = addVert(m, -hx,  hy, -hz)
  let v4 = addVert(m, -hx, -hy,  hz)
  let v5 = addVert(m,  hx, -hy,  hz)
  let v6 = addVert(m,  hx,  hy,  hz)
  let v7 = addVert(m, -hx,  hy,  hz)
  # Outward CCW winding
  addTri(m, v0, v2, v1); addTri(m, v0, v3, v2) # -Z
  addTri(m, v4, v5, v6); addTri(m, v4, v6, v7) # +Z
  addTri(m, v0, v1, v5); addTri(m, v0, v5, v4) # -Y
  addTri(m, v3, v7, v6); addTri(m, v3, v6, v2) # +Y
  addTri(m, v0, v4, v7); addTri(m, v0, v7, v3) # -X
  addTri(m, v1, v2, v6); addTri(m, v1, v6, v5) # +X

proc buildIcosahedronMesh*(m: var TriMesh, radius: float64) =
  m.numVerts = 0
  m.numTris = 0
  let t = (1.0 + cSqrt(5.0)) * 0.5
  let inv = radius / cSqrt(1.0 + t * t)
  let a = 1.0 * inv
  let b = t * inv

  discard addVert(m, -a,  b, 0.0)
  discard addVert(m,  a,  b, 0.0)
  discard addVert(m, -a, -b, 0.0)
  discard addVert(m,  a, -b, 0.0)
  discard addVert(m, 0.0, -a,  b)
  discard addVert(m, 0.0,  a,  b)
  discard addVert(m, 0.0, -a, -b)
  discard addVert(m, 0.0,  a, -b)
  discard addVert(m,  b, 0.0, -a)
  discard addVert(m,  b, 0.0,  a)
  discard addVert(m, -b, 0.0, -a)
  discard addVert(m, -b, 0.0,  a)

  const faces: array[20, array[3, int32]] = [
    [0'i32, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
    [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
    [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
    [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
  ]
  for f in faces:
    addTri(m, f[0], f[1], f[2])

proc buildPrismMesh*(m: var TriMesh, nSides: int32, rBot, rTop, halfH, twist: float64) =
  m.numVerts = 0
  m.numTris = 0
  let cBot = addVert(m, 0.0, -halfH, 0.0)
  let cTop = addVert(m, 0.0,  halfH, 0.0)
  let baseIdx = m.numVerts
  for i in 0 ..< nSides:
    let ang0 = 2.0 * PI * float64(i) / float64(nSides)
    let ang1 = ang0 + twist
    discard addVert(m, rBot * cCos(ang0), -halfH, rBot * cSin(ang0))
    discard addVert(m, rTop * cCos(ang1),  halfH, rTop * cSin(ang1))
  for i in 0 ..< nSides:
    let nxt = (i + 1) mod nSides
    let b0 = baseIdx + 2 * i
    let t0 = b0 + 1
    let b1 = baseIdx + 2 * nxt
    let t1 = b1 + 1
    # Bottom cap (-Y outward)
    addTri(m, cBot, b0, b1)
    # Top cap (+Y outward)
    addTri(m, cTop, t1, t0)
    # Side quad
    addTri(m, b0, t0, t1)
    addTri(m, b0, t1, b1)

proc buildTorusMesh*(m: var TriMesh, majorR, minorR: float64, segMaj, segMin: int32) =
  m.numVerts = 0
  m.numTris = 0
  for i in 0 ..< segMaj:
    let u = 2.0 * PI * float64(i) / float64(segMaj)
    let cu = cCos(u)
    let su = cSin(u)
    for j in 0 ..< segMin:
      let v = 2.0 * PI * float64(j) / float64(segMin)
      let r = majorR + minorR * cCos(v)
      discard addVert(m, r * cu, minorR * cSin(v), r * su)

  for i in 0 ..< segMaj:
    let iNext = (i + 1) mod segMaj
    for j in 0 ..< segMin:
      let jNext = (j + 1) mod segMin
      let v00 = i * segMin + j
      let v10 = iNext * segMin + j
      let v11 = iNext * segMin + jNext
      let v01 = i * segMin + jNext
      addTri(m, v00, v01, v11)
      addTri(m, v00, v11, v10)

proc transformMesh*(m: var TriMesh, axis: Vec3, angle: float64, offset: Vec3) =
  let al = cSqrt(vDot(axis, axis))
  let ux = axis[0] / al; let uy = axis[1] / al; let uz = axis[2] / al
  let c = cCos(angle); let s = cSin(angle); let omc = 1.0 - c
  let r00 = c + ux*ux*omc;      let r01 = ux*uy*omc - uz*s; let r02 = ux*uz*omc + uy*s
  let r10 = uy*ux*omc + uz*s; let r11 = c + uy*uy*omc;      let r12 = uy*uz*omc - ux*s
  let r20 = uz*ux*omc - uy*s; let r21 = uz*uy*omc + ux*s; let r22 = c + uz*uz*omc

  for i in 0 ..< m.numVerts:
    let v = m.verts[i]
    m.verts[i] = [
      r00 * v[0] + r01 * v[1] + r02 * v[2] + offset[0],
      r10 * v[0] + r11 * v[1] + r12 * v[2] + offset[1],
      r20 * v[0] + r21 * v[1] + r22 * v[2] + offset[2],
    ]
