import std/math

type
  Vec3* = object
    x*, y*, z*: float64

  ShellTri* = object
    v0*, v1*, v2*: int32
    dmInv00*, dmInv01*, dmInv10*, dmInv11*: float64
    restArea*: float64

  HingeStencil* = object
    e0*, e1*, opp0*, opp1*: int32
    restEdgeLen*: float64
    restDualArea*: float64
    restTheta*: float64
    restBendingFactor*: float64

  ShellMesh* = object
    nVerts*: int32
    nTris*: int32
    nHinges*: int32
    pos*: ptr UncheckedArray[Vec3]
    restPos*: ptr UncheckedArray[Vec3]
    vel*: ptr UncheckedArray[Vec3]
    force*: ptr UncheckedArray[Vec3]
    mass*: ptr UncheckedArray[float64]
    pinned*: ptr UncheckedArray[uint8]
    pinTarget*: ptr UncheckedArray[Vec3]
    tris*: ptr UncheckedArray[ShellTri]
    hinges*: ptr UncheckedArray[HingeStencil]

proc glorp_malloc*(sz: csize_t): pointer {.importc, cdecl.}

proc v3*(x, y, z: float64): Vec3 {.inline.} = Vec3(x: x, y: y, z: z)
proc `+`*(a, b: Vec3): Vec3 {.inline.} = Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)
proc `-`*(a, b: Vec3): Vec3 {.inline.} = Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)
proc `*`*(a: Vec3, s: float64): Vec3 {.inline.} = Vec3(x: a.x * s, y: a.y * s, z: a.z * s)
proc dot*(a, b: Vec3): float64 {.inline.} = a.x * b.x + a.y * b.y + a.z * b.z
proc cross*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x)
proc norm2*(a: Vec3): float64 {.inline.} = dot(a, a)
proc norm*(a: Vec3): float64 {.inline.} = sqrt(norm2(a))

proc dihedralAngle*(p0, p1, p2, p3: Vec3): float64 =
  let e = p1 - p0
  let eLen = norm(e)
  if eLen < 1.0e-12: return 0.0
  let eHat = e * (1.0 / eLen)
  let n1 = cross(p1 - p0, p2 - p0)
  let n2 = cross(p3 - p0, p1 - p0)
  let l1 = norm(n1)
  let l2 = norm(n2)
  if l1 < 1.0e-12 or l2 < 1.0e-12: return 0.0
  let u1 = n1 * (1.0 / l1)
  let u2 = n2 * (1.0 / l2)
  let cosT = clamp(dot(u1, u2), -1.0, 1.0)
  let sinT = dot(eHat, cross(u1, u2))
  arctan2(sinT, cosT)

proc buildSheetGrid*(
  nx, ny: int32,
  width, length, curvature, creaseAmp: float64,
  thickness, density: float64
): ShellMesh =
  let nVerts = (nx + 1) * (ny + 1)
  let nTris = 2 * nx * ny
  # Interior edges: horizontal interior (nx * (ny - 1)), vertical interior ((nx - 1) * ny), diagonal (nx * ny)
  let nHinges = nx * (ny - 1) + (nx - 1) * ny + nx * ny

  result.nVerts = nVerts
  result.nTris = nTris
  result.nHinges = nHinges
  result.pos = cast[ptr UncheckedArray[Vec3]](glorp_malloc(csize_t(int(nVerts) * sizeof(Vec3))))
  result.restPos = cast[ptr UncheckedArray[Vec3]](glorp_malloc(csize_t(int(nVerts) * sizeof(Vec3))))
  result.vel = cast[ptr UncheckedArray[Vec3]](glorp_malloc(csize_t(int(nVerts) * sizeof(Vec3))))
  result.force = cast[ptr UncheckedArray[Vec3]](glorp_malloc(csize_t(int(nVerts) * sizeof(Vec3))))
  result.mass = cast[ptr UncheckedArray[float64]](glorp_malloc(csize_t(int(nVerts) * sizeof(float64))))
  result.pinned = cast[ptr UncheckedArray[uint8]](glorp_malloc(csize_t(int(nVerts))))
  result.pinTarget = cast[ptr UncheckedArray[Vec3]](glorp_malloc(csize_t(int(nVerts) * sizeof(Vec3))))
  result.tris = cast[ptr UncheckedArray[ShellTri]](glorp_malloc(csize_t(int(nTris) * sizeof(ShellTri))))
  result.hinges = cast[ptr UncheckedArray[HingeStencil]](glorp_malloc(csize_t(int(nHinges) * sizeof(HingeStencil))))

  for iy in 0 .. ny:
    let vFrac = float64(iy) / float64(ny) - 0.5
    let y = vFrac * width
    for ix in 0 .. nx:
      let uFrac = float64(ix) / float64(nx)
      let x = uFrac * length
      let zArch = curvature * sin(PI * uFrac)
      let zCrease = creaseAmp * (if (ix and 1) == 1: 1.0 else: -1.0) * sin(PI * vFrac)
      let id = iy * (nx + 1) + ix
      let p = v3(x, y, zArch + zCrease)
      result.pos[id] = p
      result.restPos[id] = p
      result.vel[id] = v3(0.0, 0.0, 0.0)
      result.force[id] = v3(0.0, 0.0, 0.0)
      result.mass[id] = 0.0
      result.pinned[id] = 0'u8
      result.pinTarget[id] = p

  var ti: int32 = 0
  var hi: int32 = 0
  for iy in 0 ..< ny:
    for ix in 0 ..< nx:
      let v00 = iy * (nx + 1) + ix
      let v10 = iy * (nx + 1) + (ix + 1)
      let v01 = (iy + 1) * (nx + 1) + ix
      let v11 = (iy + 1) * (nx + 1) + (ix + 1)

      # Two triangles per quad: (v00, v10, v11) and (v00, v11, v01)
      let pairs = [(v00, v10, v11), (v00, v11, v01)]
      for tIdx in 0 .. 1:
        let (a, b, c) = pairs[tIdx]
        let p0 = result.restPos[a]
        let p1 = result.restPos[b]
        let p2 = result.restPos[c]
        let e1 = p1 - p0
        let e2 = p2 - p0
        let area = 0.5 * norm(cross(e1, e2))

        # Local orthonormal 2D material basis on rest triangle
        let uAxis = e1 * (1.0 / max(1.0e-12, norm(e1)))
        let nAxis = cross(e1, e2) * (1.0 / max(1.0e-12, norm(cross(e1, e2))))
        let vAxis = cross(nAxis, uAxis)
        let dm00 = dot(e1, uAxis)
        let dm10 = 0.0
        let dm01 = dot(e2, uAxis)
        let dm11 = dot(e2, vAxis)
        let det = dm00 * dm11 - dm10 * dm01
        let invDet = 1.0 / max(1.0e-12, abs(det))

        result.tris[ti] = ShellTri(
          v0: a, v1: b, v2: c,
          dmInv00: dm11 * invDet,
          dmInv01: -dm01 * invDet,
          dmInv10: -dm10 * invDet,
          dmInv11: dm00 * invDet,
          restArea: area
        )
        ti += 1

        let triMass = density * thickness * area / 3.0
        result.mass[a] += triMass
        result.mass[b] += triMass
        result.mass[c] += triMass

      # Diagonal hinge stencil inside quad: edge (v00, v11), wings v10 & v01
      block:
        let eLen = norm(result.restPos[v11] - result.restPos[v00])
        let a1 = 0.5 * norm(cross(result.restPos[v11] - result.restPos[v00], result.restPos[v10] - result.restPos[v00]))
        let a2 = 0.5 * norm(cross(result.restPos[v01] - result.restPos[v00], result.restPos[v11] - result.restPos[v00]))
        let dualA = max(1.0e-10, (a1 + a2) / 3.0)
        result.hinges[hi] = HingeStencil(
          e0: v00, e1: v11, opp0: v10, opp1: v01,
          restEdgeLen: eLen,
          restDualArea: dualA,
          restTheta: dihedralAngle(result.restPos[v00], result.restPos[v11], result.restPos[v10], result.restPos[v01]),
          restBendingFactor: (eLen * eLen) / dualA
        )
        hi += 1

      # Horizontal interior hinge between (ix, iy) bottom tri and (ix, iy+1) top? Wait:
      # Top edge of quad (v01, v11) shared with quad (ix, iy+1)'s bottom tri (v01, v11, v12) -> wing v00 and v12!
      if iy + 1 < ny:
        let v12 = (iy + 2) * (nx + 1) + (ix + 1)
        let eLen = norm(result.restPos[v11] - result.restPos[v01])
        let a1 = 0.5 * norm(cross(result.restPos[v11] - result.restPos[v01], result.restPos[v00] - result.restPos[v01]))
        let a2 = 0.5 * norm(cross(result.restPos[v12] - result.restPos[v01], result.restPos[v11] - result.restPos[v01]))
        let dualA = max(1.0e-10, (a1 + a2) / 3.0)
        result.hinges[hi] = HingeStencil(
          e0: v01, e1: v11, opp0: v00, opp1: v12,
          restEdgeLen: eLen,
          restDualArea: dualA,
          restTheta: dihedralAngle(result.restPos[v01], result.restPos[v11], result.restPos[v00], result.restPos[v12]),
          restBendingFactor: (eLen * eLen) / dualA
        )
        hi += 1

      # Vertical interior hinge between right edge (v10, v11) of quad (ix, iy) and left tri (v10, v21, v11) of quad (ix+1, iy)
      if ix + 1 < nx:
        let v21 = (iy + 1) * (nx + 1) + (ix + 2)
        let eLen = norm(result.restPos[v11] - result.restPos[v10])
        let a1 = 0.5 * norm(cross(result.restPos[v11] - result.restPos[v10], result.restPos[v00] - result.restPos[v10]))
        let a2 = 0.5 * norm(cross(result.restPos[v21] - result.restPos[v10], result.restPos[v11] - result.restPos[v10]))
        let dualA = max(1.0e-10, (a1 + a2) / 3.0)
        result.hinges[hi] = HingeStencil(
          e0: v10, e1: v11, opp0: v00, opp1: v21,
          restEdgeLen: eLen,
          restDualArea: dualA,
          restTheta: dihedralAngle(result.restPos[v10], result.restPos[v11], result.restPos[v00], result.restPos[v21]),
          restBendingFactor: (eLen * eLen) / dualA
        )
        hi += 1

  result.nHinges = hi
