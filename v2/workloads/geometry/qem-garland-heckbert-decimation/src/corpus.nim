{.push checks: off.}

import vec3, mesh

proc getMid(
  m: var QemMesh,
  a, b: int32,
  radius: float64,
  midKeys: var array[2048, uint64],
  midVals: var array[2048, int32],
  nMid: var int32
): int32 =
  let k = edgeKey(a, b)
  for i in 0 ..< nMid:
    if midKeys[i] == k:
      return midVals[i]
  let vm = normalize((m.verts[a].pos + m.verts[b].pos) * 0.5) * radius
  let id = m.addVertex(vm)
  midKeys[nMid] = k
  midVals[nMid] = id
  nMid += 1
  id

# Builds subdivided icosphere (subdiv=3 -> 642 verts, 1280 tris)
proc buildIcosphere*(m: var QemMesh, radius: float64, subdiv: int32) =
  m.resetMesh()
  let t = (1.0 + sqrtWasm(5.0)) * 0.5
  let baseVerts = [
    normalize(v3(-1.0, t, 0.0)),  normalize(v3(1.0, t, 0.0)),
    normalize(v3(-1.0, -t, 0.0)), normalize(v3(1.0, -t, 0.0)),
    normalize(v3(0.0, -1.0, t)),  normalize(v3(0.0, 1.0, t)),
    normalize(v3(0.0, -1.0, -t)), normalize(v3(0.0, 1.0, -t)),
    normalize(v3(t, 0.0, -1.0)),  normalize(v3(t, 0.0, 1.0)),
    normalize(v3(-t, 0.0, -1.0)), normalize(v3(-t, 0.0, 1.0)),
  ]
  for v in baseVerts:
    discard m.addVertex(v * radius)

  var faces: array[1280, array[3, int32]]
  var nextFaces: array[1280, array[3, int32]]
  let initFaces = [
    [0'i32,11,5], [0,5,1],   [0,1,7],   [0,7,10],  [0,10,11],
    [1,5,9],      [5,11,4],  [11,10,2], [10,7,6],  [7,1,8],
    [3,9,4],      [3,4,2],   [3,2,6],   [3,6,8],   [3,8,9],
    [4,9,5],      [2,4,11],  [6,2,10],  [8,6,7],   [9,8,1],
  ]
  var nf: int32 = 20
  for i in 0 ..< 20:
    faces[i] = initFaces[i]

  # Edge midpoint cache per subdivision level
  var midKeys: array[2048, uint64]
  var midVals: array[2048, int32]
  var nMid: int32 = 0

  for _ in 0 ..< subdiv:
    nMid = 0
    var nnf: int32 = 0
    for f in 0 ..< nf:
      let i0 = faces[f][0]
      let i1 = faces[f][1]
      let i2 = faces[f][2]
      let a = getMid(m, i0, i1, radius, midKeys, midVals, nMid)
      let b = getMid(m, i1, i2, radius, midKeys, midVals, nMid)
      let c = getMid(m, i2, i0, radius, midKeys, midVals, nMid)
      nextFaces[nnf] = [i0, a, c]; nnf += 1
      nextFaces[nnf] = [i1, b, a]; nnf += 1
      nextFaces[nnf] = [i2, c, b]; nnf += 1
      nextFaces[nnf] = [a, b, c];  nnf += 1
    for i in 0 ..< nnf:
      faces[i] = nextFaces[i]
    nf = nnf

  for f in 0 ..< nf:
    discard m.addTriangle(faces[f][0], faces[f][1], faces[f][2])

# Builds closed genus-1 torus (32 x 20 -> 640 verts, 1280 tris)
proc buildTorus*(m: var QemMesh, majorR, minorR: float64, nu, nv: int32) =
  m.resetMesh()
  for iu in 0 ..< nu:
    let u = 2.0 * PI * float64(iu) / float64(nu)
    let cu = cosApprox(u)
    let su = sinApprox(u)
    for iv in 0 ..< nv:
      let v = 2.0 * PI * float64(iv) / float64(nv)
      let cv = cosApprox(v)
      let sv = sinApprox(v)
      let rr = majorR + minorR * cv
      discard m.addVertex(v3(rr * cu, rr * su, minorR * sv))

  for iu in 0 ..< nu:
    let nuNext = (iu + 1) mod nu
    for iv in 0 ..< nv:
      let nvNext = (iv + 1) mod nv
      let a = iu * nv + iv
      let b = nuNext * nv + iv
      let c = nuNext * nv + nvNext
      let d = iu * nv + nvNext
      discard m.addTriangle(a, b, c)
      discard m.addTriangle(a, c, d)

# Builds open terrain heightfield with sharp diagonal ridge (32 x 32 -> 1024 verts, 1922 tris)
proc buildRidgeTerrain*(m: var QemMesh, gridN: int32) =
  m.resetMesh()
  for iy in 0 ..< gridN:
    let y = (float64(iy) / float64(gridN - 1) - 0.5) * 10.0
    for ix in 0 ..< gridN:
      let x = (float64(ix) / float64(gridN - 1) - 0.5) * 10.0
      let ridgeDist = x + 0.6 * y
      let absR = if ridgeDist < 0.0: -ridgeDist else: ridgeDist
      let ridge = if absR < 2.2: (2.2 - absR) * 0.85 else: 0.0
      let ripple = 0.25 * sinApprox(x * 1.1) * cosApprox(y * 1.1)
      discard m.addVertex(v3(x, y, ridge + ripple))

  for iy in 0 ..< gridN - 1:
    for ix in 0 ..< gridN - 1:
      let a = iy * gridN + ix
      let b = a + 1
      let c = a + gridN + 1
      let d = a + gridN
      discard m.addTriangle(a, b, c)
      discard m.addTriangle(a, c, d)
