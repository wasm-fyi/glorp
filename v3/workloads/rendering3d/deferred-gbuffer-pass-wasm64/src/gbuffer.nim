import std/math
import math3d

const
  Width* = 160
  Height* = 120
  NumPix* = Width * Height
  TileSize* = 16
  TilesX* = 10
  TilesY* = 8
  NumTiles* = TilesX * TilesY
  MaxLights* = 24
  MaxVerts* = 1024
  MaxTris* = 1536

type
  PointLight* = object
    worldPos*: Vec3
    viewPos*: Vec3
    radius*: float32
    color*: Vec3
    intensity*: float32

  GVertex* = object
    pos*: Vec3
    normal*: Vec3
    albedo*: Vec3
    roughness*: float32
    metallic*: float32

  GTri* = object
    i0*, i1*, i2*: uint16

  GBuffer* = object
    # Target 0: Albedo RGB8
    albedoR*: array[NumPix, uint8]
    albedoG*: array[NumPix, uint8]
    albedoB*: array[NumPix, uint8]
    # Target 1: Octahedral view-space normal (2x int16 snorm)
    octNx*: array[NumPix, int16]
    octNy*: array[NumPix, int16]
    # Target 2: Roughness / Metallic / AO
    roughness*: array[NumPix, uint8]
    metallic*: array[NumPix, uint8]
    ao*: array[NumPix, uint8]
    # Target 3: View-space linear depth (-viewPos.z > 0)
    depth*: array[NumPix, float32]
    # Output lit framebuffer
    litRgb*: array[NumPix * 3, uint8]
    # Tiled light culling structures
    tileMinZ*: array[NumTiles, float32]
    tileMaxZ*: array[NumTiles, float32]
    tileLightCount*: array[NumTiles, uint8]
    tileLights*: array[NumTiles * MaxLights, uint8]
    # Geometry scratch
    verts*: array[MaxVerts, GVertex]
    numVerts*: int
    tris*: array[MaxTris, GTri]
    numTris*: int
    lights*: array[MaxLights, PointLight]
    # Telemetry
    pixelsShaded*: int
    lightEvals*: int

proc clearGBuffer*(gb: var GBuffer) =
  for i in 0 ..< NumPix:
    gb.albedoR[i] = 16'u8
    gb.albedoG[i] = 20'u8
    gb.albedoB[i] = 30'u8
    gb.octNx[i] = 0'i16
    gb.octNy[i] = 0'i16
    gb.roughness[i] = 200'u8
    gb.metallic[i] = 0'u8
    gb.ao[i] = 255'u8
    gb.depth[i] = 1e6'f32
  gb.pixelsShaded = 0
  gb.lightEvals = 0

proc addBox(gb: var GBuffer, mn, mx, albedo: Vec3, rough, metal: float32) =
  let faces: array[6, tuple[n: Vec3, c: array[4, Vec3]]] = [
    (v3(0, 0, 1), [v3(mn.x, mn.y, mx.z), v3(mx.x, mn.y, mx.z), v3(mx.x, mx.y, mx.z), v3(mn.x, mx.y, mx.z)]),
    (v3(0, 0, -1), [v3(mx.x, mn.y, mn.z), v3(mn.x, mn.y, mn.z), v3(mn.x, mx.y, mn.z), v3(mx.x, mx.y, mn.z)]),
    (v3(1, 0, 0), [v3(mx.x, mn.y, mx.z), v3(mx.x, mn.y, mn.z), v3(mx.x, mx.y, mn.z), v3(mx.x, mx.y, mx.z)]),
    (v3(-1, 0, 0), [v3(mn.x, mn.y, mn.z), v3(mn.x, mn.y, mx.z), v3(mn.x, mx.y, mx.z), v3(mn.x, mx.y, mn.z)]),
    (v3(0, 1, 0), [v3(mn.x, mx.y, mx.z), v3(mx.x, mx.y, mx.z), v3(mx.x, mx.y, mn.z), v3(mn.x, mx.y, mn.z)]),
    (v3(0, -1, 0), [v3(mn.x, mn.y, mn.z), v3(mx.x, mn.y, mn.z), v3(mx.x, mn.y, mx.z), v3(mn.x, mn.y, mx.z)])
  ]
  for f in faces:
    if gb.numVerts + 4 > MaxVerts or gb.numTris + 2 > MaxTris:
      return
    let base = uint16(gb.numVerts)
    for k in 0 ..< 4:
      gb.verts[gb.numVerts] = GVertex(
        pos: f.c[k],
        normal: f.n,
        albedo: albedo,
        roughness: rough,
        metallic: metal
      )
      gb.numVerts += 1
    gb.tris[gb.numTris] = GTri(i0: base, i1: base + 1, i2: base + 2)
    gb.numTris += 1
    gb.tris[gb.numTris] = GTri(i0: base, i1: base + 2, i2: base + 3)
    gb.numTris += 1

proc addSphere(gb: var GBuffer, center: Vec3, radius: float32, albedo: Vec3, rough, metal: float32, rings, sectors: int) =
  let base = gb.numVerts
  for r in 0 .. rings:
    let theta = PI * float64(r) / float64(rings)
    let st = float32(sin(theta))
    let ct = float32(cos(theta))
    for s in 0 ..< sectors:
      if gb.numVerts >= MaxVerts:
        return
      let phi = 2.0 * PI * float64(s) / float64(sectors)
      let sp = float32(sin(phi))
      let cp = float32(cos(phi))
      let n = v3(st * cp, ct, st * sp)
      gb.verts[gb.numVerts] = GVertex(
        pos: center + n * radius,
        normal: n,
        albedo: albedo,
        roughness: rough,
        metallic: metal
      )
      gb.numVerts += 1
  for r in 0 ..< rings:
    for s in 0 ..< sectors:
      if gb.numTris + 2 > MaxTris:
        return
      let ns = (s + 1) mod sectors
      let a = uint16(base + r * sectors + s)
      let b = uint16(base + (r + 1) * sectors + s)
      let c = uint16(base + (r + 1) * sectors + ns)
      let d = uint16(base + r * sectors + ns)
      if r > 0:
        gb.tris[gb.numTris] = GTri(i0: a, i1: d, i2: c)
        gb.numTris += 1
      if r + 1 < rings:
        gb.tris[gb.numTris] = GTri(i0: a, i1: c, i2: b)
        gb.numTris += 1

proc buildScene*(gb: var GBuffer) =
  gb.numVerts = 0
  gb.numTris = 0
  # Tiled ground slab
  for gx in -3 .. 2:
    for gz in -3 .. 2:
      let x0 = float32(gx) * 2.0'f32
      let z0 = float32(gz) * 2.0'f32
      let checker = ((gx + gz) and 1) == 0
      let col = if checker: v3(0.72, 0.74, 0.78) else: v3(0.28, 0.31, 0.36)
      let rgh = if checker: 0.35'f32 else: 0.68'f32
      let met = if checker: 0.15'f32 else: 0.05'f32
      addBox(gb, v3(x0, -0.4, z0), v3(x0 + 2.0, 0.0, z0 + 2.0), col, rgh, met)

  # Metallic & dielectric architectural monoliths
  addBox(gb, v3(-2.6, 0.0, -2.4), v3(-1.6, 2.5, -1.4), v3(0.85, 0.32, 0.25), 0.28, 0.75)
  addBox(gb, v3(1.6, 0.0, -2.2), v3(2.5, 2.2, -1.3), v3(0.26, 0.75, 0.85), 0.22, 0.85)
  addBox(gb, v3(-2.2, 0.0, 1.4), v3(-1.2, 1.8, 2.3), v3(0.88, 0.72, 0.24), 0.45, 0.60)
  addBox(gb, v3(1.4, 0.0, 1.3), v3(2.4, 2.0, 2.2), v3(0.35, 0.82, 0.46), 0.55, 0.20)

  # Hero spheres with contrasting PBR roughness/metallicity
  addSphere(gb, v3(0.0, 1.05, 0.0), 1.05, v3(0.92, 0.78, 0.45), 0.18, 0.92, 12, 18)
  addSphere(gb, v3(-1.45, 0.65, 0.15), 0.65, v3(0.82, 0.28, 0.44), 0.42, 0.12, 10, 14)
  addSphere(gb, v3(1.45, 0.65, -0.15), 0.65, v3(0.24, 0.56, 0.94), 0.26, 0.65, 10, 14)

type
  ProjVert = object
    sx, sy, viewZ, invW: float32
    viewN: Vec3
    albedo: Vec3
    rough, metal: float32

proc edgeFn(ax, ay, bx, by, cx, cy: float32): float32 {.inline.} =
  (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

proc clampU8(x: float32): uint8 {.inline.} =
  if x <= 0.0'f32: 0'u8
  elif x >= 255.0'f32: 255'u8
  else: uint8(x)

proc rasterizeGBuffer*(gb: var GBuffer, view, proj: Mat4) =
  for ti in 0 ..< gb.numTris:
    let tri = gb.tris[ti]
    let vs = [gb.verts[tri.i0], gb.verts[tri.i1], gb.verts[tri.i2]]
    var pv: array[3, ProjVert]
    var ok = true
    for k in 0 ..< 3:
      let wp = Vec4(x: vs[k].pos.x, y: vs[k].pos.y, z: vs[k].pos.z, w: 1.0'f32)
      let vp = mulVec4(view, wp)
      let cp = mulVec4(proj, vp)
      if cp.w <= 0.25'f32 or -vp.z <= 0.25'f32:
        ok = false
        break
      let invW = 1.0'f32 / cp.w
      pv[k] = ProjVert(
        sx: (cp.x * invW * 0.5'f32 + 0.5'f32) * float32(Width),
        sy: (0.5'f32 - cp.y * invW * 0.5'f32) * float32(Height),
        viewZ: -vp.z,
        invW: invW,
        viewN: normalize(mulDir(view, vs[k].normal)),
        albedo: vs[k].albedo,
        rough: vs[k].roughness,
        metal: vs[k].metallic
      )
    if not ok:
      continue

    let area = edgeFn(pv[0].sx, pv[0].sy, pv[1].sx, pv[1].sy, pv[2].sx, pv[2].sy)
    if area <= 0.05'f32:
      continue
    let invArea = 1.0'f32 / area

    let minXf = min(pv[0].sx, min(pv[1].sx, pv[2].sx))
    let maxXf = max(pv[0].sx, max(pv[1].sx, pv[2].sx))
    let minYf = min(pv[0].sy, min(pv[1].sy, pv[2].sy))
    let maxYf = max(pv[0].sy, max(pv[1].sy, pv[2].sy))

    var x0 = int(minXf)
    var x1 = int(maxXf) + 1
    var y0 = int(minYf)
    var y1 = int(maxYf) + 1
    if x0 < 0: x0 = 0
    if y0 < 0: y0 = 0
    if x1 >= Width: x1 = Width - 1
    if y1 >= Height: y1 = Height - 1

    for y in y0 .. y1:
      let py = float32(y) + 0.5'f32
      for x in x0 .. x1:
        let px = float32(x) + 0.5'f32
        let w0 = edgeFn(pv[1].sx, pv[1].sy, pv[2].sx, pv[2].sy, px, py)
        let w1 = edgeFn(pv[2].sx, pv[2].sy, pv[0].sx, pv[0].sy, px, py)
        let w2 = edgeFn(pv[0].sx, pv[0].sy, pv[1].sx, pv[1].sy, px, py)
        if w0 < 0.0'f32 or w1 < 0.0'f32 or w2 < 0.0'f32:
          continue

        let b0 = w0 * invArea
        let b1 = w1 * invArea
        let b2 = w2 * invArea
        let iw0 = b0 * pv[0].invW
        let iw1 = b1 * pv[1].invW
        let iw2 = b2 * pv[2].invW
        let iwSum = iw0 + iw1 + iw2
        if iwSum <= 1e-8'f32:
          continue
        let wScale = 1.0'f32 / iwSum
        let z = (iw0 * pv[0].viewZ + iw1 * pv[1].viewZ + iw2 * pv[2].viewZ) * wScale
        let idx = y * Width + x
        if z >= gb.depth[idx]:
          continue

        gb.depth[idx] = z
        let ar = (iw0 * pv[0].albedo.x + iw1 * pv[1].albedo.x + iw2 * pv[2].albedo.x) * wScale
        let ag = (iw0 * pv[0].albedo.y + iw1 * pv[1].albedo.y + iw2 * pv[2].albedo.y) * wScale
        let ab = (iw0 * pv[0].albedo.z + iw1 * pv[1].albedo.z + iw2 * pv[2].albedo.z) * wScale
        gb.albedoR[idx] = clampU8(ar * 255.0'f32)
        gb.albedoG[idx] = clampU8(ag * 255.0'f32)
        gb.albedoB[idx] = clampU8(ab * 255.0'f32)

        let nx = (iw0 * pv[0].viewN.x + iw1 * pv[1].viewN.x + iw2 * pv[2].viewN.x) * wScale
        let ny = (iw0 * pv[0].viewN.y + iw1 * pv[1].viewN.y + iw2 * pv[2].viewN.y) * wScale
        let nz = (iw0 * pv[0].viewN.z + iw1 * pv[1].viewN.z + iw2 * pv[2].viewN.z) * wScale
        let oct = encodeOct(normalize(v3(nx, ny, nz)))
        gb.octNx[idx] = oct[0]
        gb.octNy[idx] = oct[1]

        let rgh = (iw0 * pv[0].rough + iw1 * pv[1].rough + iw2 * pv[2].rough) * wScale
        let met = (iw0 * pv[0].metal + iw1 * pv[1].metal + iw2 * pv[2].metal) * wScale
        gb.roughness[idx] = clampU8(rgh * 255.0'f32)
        gb.metallic[idx] = clampU8(met * 255.0'f32)
        # Screen-edge/height pseudo-AO stored in G-Buffer target 2
        let aoVal = clamp(0.65'f32 + 0.35'f32 * clamp(nz, 0.0'f32, 1.0'f32), 0.3'f32, 1.0'f32)
        gb.ao[idx] = clampU8(aoVal * 255.0'f32)

proc setupLights*(gb: var GBuffer, view: Mat4, phase: float32) =
  for i in 0 ..< MaxLights:
    let a = float64(i) * (2.0 * PI / float64(MaxLights)) + float64(phase)
    let ring = if (i and 1) == 0: 2.8'f32 else: 4.3'f32
    let h = 0.8'f32 + 1.4'f32 * float32(0.5 + 0.5 * sin(float64(i) * 1.3 + float64(phase)))
    let wp = v3(ring * float32(cos(a)), h, ring * float32(sin(a)))
    let vp4 = mulVec4(view, Vec4(x: wp.x, y: wp.y, z: wp.z, w: 1.0'f32))
    let col = v3(
      0.45'f32 + 0.55'f32 * float32(0.5 + 0.5 * cos(a * 1.0)),
      0.45'f32 + 0.55'f32 * float32(0.5 + 0.5 * cos(a * 1.0 + 2.1)),
      0.45'f32 + 0.55'f32 * float32(0.5 + 0.5 * cos(a * 1.0 + 4.2))
    )
    gb.lights[i] = PointLight(
      worldPos: wp,
      viewPos: v3(vp4.x, vp4.y, vp4.z),
      radius: if (i mod 3) == 0: 3.1'f32 else: 2.2'f32,
      color: col,
      intensity: 1.9'f32
    )

proc cullLightsToTiles*(gb: var GBuffer, fovY, aspect: float32) =
  let tanHalfY = float32(sin(float64(fovY) * 0.5) / cos(float64(fovY) * 0.5))
  let tanHalfX = tanHalfY * aspect

  for ty in 0 ..< TilesY:
    let y0 = ty * TileSize
    let y1 = min((ty + 1) * TileSize, Height)
    for tx in 0 ..< TilesX:
      let x0 = tx * TileSize
      let x1 = min((tx + 1) * TileSize, Width)
      let tIdx = ty * TilesX + tx

      var minZ = 1e6'f32
      var maxZ = 0.0'f32
      for py in y0 ..< y1:
        for px in x0 ..< x1:
          let d = gb.depth[py * Width + px]
          if d < 1e5'f32:
            if d < minZ: minZ = d
            if d > maxZ: maxZ = d
      gb.tileMinZ[tIdx] = minZ
      gb.tileMaxZ[tIdx] = maxZ
      gb.tileLightCount[tIdx] = 0'u8

      if minZ > 1e5'f32:
        continue

      # Tile frustum view-space center ray + bounding cone approximation for fast sphere-tile test
      let u0 = (float32(x0) / float32(Width)) * 2.0'f32 - 1.0'f32
      let u1 = (float32(x1) / float32(Width)) * 2.0'f32 - 1.0'f32
      let v0 = 1.0'f32 - (float32(y1) / float32(Height)) * 2.0'f32
      let v1 = 1.0'f32 - (float32(y0) / float32(Height)) * 2.0'f32

      for li in 0 ..< MaxLights:
        let l = gb.lights[li]
        let lz = -l.viewPos.z
        if lz + l.radius < minZ or lz - l.radius > maxZ:
          continue
        if lz <= 0.1'f32 and lz + l.radius <= 0.1'f32:
          continue
        let zRef = clamp(lz, minZ, maxZ)
        let xMinTile = u0 * tanHalfX * zRef
        let xMaxTile = u1 * tanHalfX * zRef
        let yMinTile = v0 * tanHalfY * zRef
        let yMaxTile = v1 * tanHalfY * zRef
        let cx = clamp(l.viewPos.x, xMinTile, xMaxTile)
        let cy = clamp(l.viewPos.y, yMinTile, yMaxTile)
        let dx = l.viewPos.x - cx
        let dy = l.viewPos.y - cy
        let dz = lz - clamp(lz, minZ, maxZ)
        if dx * dx + dy * dy + dz * dz <= l.radius * l.radius:
          let cnt = int(gb.tileLightCount[tIdx])
          if cnt < MaxLights:
            gb.tileLights[tIdx * MaxLights + cnt] = uint8(li)
            gb.tileLightCount[tIdx] = uint8(cnt + 1)

proc deferredLightPass*(gb: var GBuffer, fovY, aspect: float32) =
  let tanHalfY = float32(sin(float64(fovY) * 0.5) / cos(float64(fovY) * 0.5))
  let tanHalfX = tanHalfY * aspect

  for y in 0 ..< Height:
    let ndcY = 1.0'f32 - ((float32(y) + 0.5'f32) / float32(Height)) * 2.0'f32
    let ty = y div TileSize
    for x in 0 ..< Width:
      let idx = y * Width + x
      let d = gb.depth[idx]
      if d >= 1e5'f32:
        gb.litRgb[idx * 3 + 0] = gb.albedoR[idx]
        gb.litRgb[idx * 3 + 1] = gb.albedoG[idx]
        gb.litRgb[idx * 3 + 2] = gb.albedoB[idx]
        continue

      gb.pixelsShaded += 1
      let ndcX = ((float32(x) + 0.5'f32) / float32(Width)) * 2.0'f32 - 1.0'f32
      let viewPos = v3(ndcX * tanHalfX * d, ndcY * tanHalfY * d, -d)
      let viewDir = normalize(v3(-viewPos.x, -viewPos.y, -viewPos.z))
      let n = decodeOct(gb.octNx[idx], gb.octNy[idx])

      let baseCol = v3(
        float32(gb.albedoR[idx]) * (1.0'f32 / 255.0'f32),
        float32(gb.albedoG[idx]) * (1.0'f32 / 255.0'f32),
        float32(gb.albedoB[idx]) * (1.0'f32 / 255.0'f32)
      )
      let rough = clamp(float32(gb.roughness[idx]) * (1.0'f32 / 255.0'f32), 0.08'f32, 1.0'f32)
      let metal = float32(gb.metallic[idx]) * (1.0'f32 / 255.0'f32)
      let ao = float32(gb.ao[idx]) * (1.0'f32 / 255.0'f32)

      let f0 = v3(
        0.04'f32 * (1.0'f32 - metal) + baseCol.x * metal,
        0.04'f32 * (1.0'f32 - metal) + baseCol.y * metal,
        0.04'f32 * (1.0'f32 - metal) + baseCol.z * metal
      )
      let diffAlbedo = baseCol * (1.0'f32 - metal)

      # Ambient term modulated by G-Buffer AO
      var accum = baseCol * (0.09'f32 * ao)

      let tx = x div TileSize
      let tIdx = ty * TilesX + tx
      let lCount = int(gb.tileLightCount[tIdx])
      let lBase = tIdx * MaxLights

      let alpha2 = rough * rough
      let a2sq = alpha2 * alpha2
      let ndotv = max(dot(n, viewDir), 0.001'f32)

      for k in 0 ..< lCount:
        let li = int(gb.tileLights[lBase + k])
        let l = gb.lights[li]
        let toL = l.viewPos - viewPos
        let dist2 = dot(toL, toL)
        let r2 = l.radius * l.radius
        if dist2 >= r2 or dist2 < 1e-6'f32:
          continue
        gb.lightEvals += 1

        let dist = sqrt(dist2)
        let lDir = toL * (1.0'f32 / dist)
        let ndotl = dot(n, lDir)
        if ndotl <= 0.0'f32:
          continue

        let ratio2 = dist2 / r2
        let atten = (1.0'f32 - ratio2) * (1.0'f32 - ratio2) * l.intensity / (1.0'f32 + 0.35'f32 * dist2)

        let hVec = normalize(lDir + viewDir)
        let ndoth = max(dot(n, hVec), 0.0'f32)
        let vdoth = max(dot(viewDir, hVec), 0.0'f32)

        # GGX NDF + Schlick Fresnel approximation
        let denom = ndoth * ndoth * (a2sq - 1.0'f32) + 1.0'f32
        let ndf = a2sq / (3.14159265'f32 * denom * denom + 1e-5'f32)
        let fresPow = pow(1.0'f32 - vdoth, 5.0'f32)
        let fTerm = v3(
          f0.x + (1.0'f32 - f0.x) * fresPow,
          f0.y + (1.0'f32 - f0.y) * fresPow,
          f0.z + (1.0'f32 - f0.z) * fresPow
        )
        let specScale = min(ndf / (4.0'f32 * ndotv * ndotl + 0.15'f32), 6.0'f32)
        let rad = l.color * (atten * ndotl)
        accum.x += (diffAlbedo.x * 0.31830989'f32 + fTerm.x * specScale) * rad.x
        accum.y += (diffAlbedo.y * 0.31830989'f32 + fTerm.y * specScale) * rad.y
        accum.z += (diffAlbedo.z * 0.31830989'f32 + fTerm.z * specScale) * rad.z

      # Reinhard tone mapping
      let tr = accum.x / (1.0'f32 + accum.x)
      let tg = accum.y / (1.0'f32 + accum.y)
      let tb = accum.z / (1.0'f32 + accum.z)
      gb.litRgb[idx * 3 + 0] = clampU8(sqrt(tr) * 255.0'f32)
      gb.litRgb[idx * 3 + 1] = clampU8(sqrt(tg) * 255.0'f32)
      gb.litRgb[idx * 3 + 2] = clampU8(sqrt(tb) * 255.0'f32)
