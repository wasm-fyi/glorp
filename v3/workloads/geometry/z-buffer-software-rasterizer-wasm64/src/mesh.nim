{.push checks: off.}

import math3d

const
  MaxMeshVerts* = 2048
  MaxMeshTris* = 4096
  TexSize* = 64

type
  Vertex* = object
    pos*: Vec3f
    normal*: Vec3f
    u*, v*: float32
    r*, g*, b*: float32

  TriIndex* = object
    i0*, i1*, i2*: uint16

  Mesh* = object
    numVerts*: int32
    numTris*: int32
    verts*: array[MaxMeshVerts, Vertex]
    tris*: array[MaxMeshTris, TriIndex]

var gTex*: array[TexSize * TexSize, uint32]

proc initProceduralTexture*() =
  for y in 0 ..< TexSize:
    for x in 0 ..< TexSize:
      let checker = ((x shr 3) xor (y shr 3)) and 1
      let border = (x and 7) == 0 or (y and 7) == 0
      let r = uint32(if border: 235 elif checker != 0: 210 else: 65)
      let g = uint32(if border: 215 elif checker != 0: 145 else: 130)
      let b = uint32(if border: 185 elif checker != 0: 75 else: 200)
      gTex[y * TexSize + x] = r or (g shl 8) or (b shl 16) or 0xFF000000'u32

proc sampleTexture*(u, v: float32): Vec3f {.inline.} =
  # Nearest-neighbor wrapped texture lookup for fast & crisp software shading
  let fu = u - float32(int32(u))
  let fv = v - float32(int32(v))
  let wu = if fu < 0.0'f32: fu + 1.0'f32 else: fu
  let wv = if fv < 0.0'f32: fv + 1.0'f32 else: fv
  let tx = int32(wu * float32(TexSize - 1)) and (TexSize - 1)
  let ty = int32(wv * float32(TexSize - 1)) and (TexSize - 1)
  let px = gTex[ty * TexSize + tx]
  const Inv255 = 1.0'f32 / 255.0'f32
  vec3(
    float32(px and 0xFF'u32) * Inv255,
    float32((px shr 8) and 0xFF'u32) * Inv255,
    float32((px shr 16) and 0xFF'u32) * Inv255
  )

proc buildTorus*(m: var Mesh, majorR, minorR: float32, segMajor, segMinor: int32) =
  m.numVerts = 0
  m.numTris = 0
  const TwoPi = 6.283185307179586'f32

  for i in 0 .. segMajor:
    let u = float32(i) / float32(segMajor)
    let phi = u * TwoPi
    let cp = cCosf(phi)
    let sp = cSinf(phi)
    for j in 0 .. segMinor:
      let v = float32(j) / float32(segMinor)
      let theta = v * TwoPi
      let ct = cCosf(theta)
      let st = cSinf(theta)

      let r = majorR + minorR * ct
      let pos = vec3(r * cp, minorR * st, r * sp)
      let nrm = normalize(vec3(ct * cp, st, ct * sp))
      m.verts[m.numVerts] = Vertex(
        pos: pos,
        normal: nrm,
        u: u * 4.0'f32,
        v: v * 2.0'f32,
        r: 0.95'f32,
        g: 0.55'f32 + 0.35'f32 * ct,
        b: 0.35'f32 + 0.45'f32 * st
      )
      inc m.numVerts

  let stride = segMinor + 1
  for i in 0 ..< segMajor:
    for j in 0 ..< segMinor:
      let a = uint16(i * stride + j)
      let b = uint16((i + 1) * stride + j)
      let c = uint16((i + 1) * stride + (j + 1))
      let d = uint16(i * stride + (j + 1))
      m.tris[m.numTris] = TriIndex(i0: a, i1: d, i2: c); inc m.numTris
      m.tris[m.numTris] = TriIndex(i0: a, i1: c, i2: b); inc m.numTris

proc buildSphere*(m: var Mesh, radius: float32, rings, sectors: int32) =
  m.numVerts = 0
  m.numTris = 0
  const Pi = 3.141592653589793'f32
  const TwoPi = 6.283185307179586'f32

  for r in 0 .. rings:
    let v = float32(r) / float32(rings)
    let phi = v * Pi
    let sp = cSinf(phi)
    let cp = cCosf(phi)
    for s in 0 .. sectors:
      let u = float32(s) / float32(sectors)
      let theta = u * TwoPi
      let nx = sp * cCosf(theta)
      let ny = cp
      let nz = sp * cSinf(theta)
      m.verts[m.numVerts] = Vertex(
        pos: vec3(nx * radius, ny * radius, nz * radius),
        normal: vec3(nx, ny, nz),
        u: u * 3.0'f32,
        v: v * 2.0'f32,
        r: 0.45'f32 + 0.45'f32 * nx,
        g: 0.65'f32 + 0.30'f32 * ny,
        b: 0.85'f32
      )
      inc m.numVerts

  let stride = sectors + 1
  for r in 0 ..< rings:
    for s in 0 ..< sectors:
      let a = uint16(r * stride + s)
      let b = uint16((r + 1) * stride + s)
      let c = uint16((r + 1) * stride + (s + 1))
      let d = uint16(r * stride + (s + 1))
      if r != 0:
        m.tris[m.numTris] = TriIndex(i0: a, i1: d, i2: b); inc m.numTris
      if r != rings - 1:
        m.tris[m.numTris] = TriIndex(i0: b, i1: d, i2: c); inc m.numTris

proc buildTerrain*(m: var Mesh, gridN: int32, span: float32) =
  m.numVerts = 0
  m.numTris = 0
  let step = span / float32(gridN)
  let half = span * 0.5'f32

  for gz in 0 .. gridN:
    let z = -half + float32(gz) * step
    for gx in 0 .. gridN:
      let x = -half + float32(gx) * step
      let h = 0.45'f32 * cSinf(x * 1.3'f32) * cCosf(z * 1.1'f32) + 0.2'f32 * cCosf((x + z) * 2.1'f32)
      let dhdx = 0.45'f32 * 1.3'f32 * cCosf(x * 1.3'f32) * cCosf(z * 1.1'f32) - 0.2'f32 * 2.1'f32 * cSinf((x + z) * 2.1'f32)
      let dhdz = -0.45'f32 * 1.1'f32 * cSinf(x * 1.3'f32) * cSinf(z * 1.1'f32) - 0.2'f32 * 2.1'f32 * cSinf((x + z) * 2.1'f32)
      let nrm = normalize(vec3(-dhdx, 1.0'f32, -dhdz))
      let elev = (h + 0.65'f32) * 0.75'f32
      m.verts[m.numVerts] = Vertex(
        pos: vec3(x, h - 1.35'f32, z),
        normal: nrm,
        u: float32(gx) / float32(gridN) * 4.0'f32,
        v: float32(gz) / float32(gridN) * 4.0'f32,
        r: 0.35'f32 + 0.55'f32 * elev,
        g: 0.75'f32 - 0.20'f32 * elev,
        b: 0.30'f32 + 0.35'f32 * (1.0'f32 - elev)
      )
      inc m.numVerts

  let stride = gridN + 1
  for gz in 0 ..< gridN:
    for gx in 0 ..< gridN:
      let a = uint16(gz * stride + gx)
      let b = uint16((gz + 1) * stride + gx)
      let c = uint16((gz + 1) * stride + (gx + 1))
      let d = uint16(gz * stride + (gx + 1))
      m.tris[m.numTris] = TriIndex(i0: a, i1: d, i2: c); inc m.numTris
      m.tris[m.numTris] = TriIndex(i0: a, i1: c, i2: b); inc m.numTris
