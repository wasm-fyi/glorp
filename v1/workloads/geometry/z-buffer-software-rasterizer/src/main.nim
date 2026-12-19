{.push checks: off.}

import math3d
import mesh
import tiler
import raster

var
  gTiler: TileBinner
  gFb: Framebuffer
  gTorus: Mesh
  gSphere: Mesh
  gTerrain: Mesh

proc fnv1a64U32(h: uint64, v: uint32): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 4:
    acc = acc xor ((uint64(v) shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc submitMesh(tb: var TileBinner, m: Mesh, mvp: Mat4f, modelMat: Mat4f) =
  var inTri: array[3, ClipVertex]
  var clipped: array[4, ClipVertex]

  for t in 0 ..< m.numTris:
    let idx = m.tris[t]
    let verts = [m.verts[idx.i0], m.verts[idx.i1], m.verts[idx.i2]]
    var allOut = true
    var anyBehindNear = false

    for k in 0 ..< 3:
      let v = verts[k]
      let cp = mulVec4(mvp, Vec4f(x: v.pos.x, y: v.pos.y, z: v.pos.z, w: 1.0'f32))
      let wn = mulVec4(modelMat, Vec4f(x: v.normal.x, y: v.normal.y, z: v.normal.z, w: 0.0'f32))
      if cp.z + cp.w >= 0.0'f32:
        allOut = false
      else:
        anyBehindNear = true
      inTri[k] = ClipVertex(
        clip: cp,
        normal: normalize(vec3(wn.x, wn.y, wn.z)),
        u: v.u, v: v.v,
        r: v.r, g: v.g, b: v.b
      )

    if allOut:
      continue

    if not anyBehindNear:
      let sv0 = projectVertex(inTri[0])
      let sv1 = projectVertex(inTri[1])
      let sv2 = projectVertex(inTri[2])
      submitScreenTriangle(tb, sv0, sv1, sv2)
    else:
      let nOut = clipNearPlane(inTri, clipped)
      if nOut >= 3:
        let sv0 = projectVertex(clipped[0])
        for k in 1 ..< (nOut - 1):
          let sv1 = projectVertex(clipped[k])
          let sv2 = projectVertex(clipped[k + 1])
          submitScreenTriangle(tb, sv0, sv1, sv2)

proc makeClipVertex(ndcX, ndcY, ndcZ, w, r, g, b, u, v: float32): ScreenVertex =
  projectVertex(ClipVertex(
    clip: Vec4f(x: ndcX * w, y: ndcY * w, z: ndcZ * w, w: w),
    normal: vec3(0.0'f32, 0.0'f32, 1.0'f32),
    u: u, v: v, r: r, g: g, b: b
  ))

proc verifyKATs(): bool =
  # KAT 1: Watertight shared diagonal edge across a 64x64 pixel quad
  resetTiles(gTiler)
  clearFramebuffer(gFb, 0xFF000000'u32, zmDepth16)
  let q0 = makeClipVertex(-0.25'f32, -0.25'f32, 0.0'f32, 1.0'f32, 1, 0, 0, 0, 0)
  let q1 = makeClipVertex(0.25'f32, -0.25'f32, 0.0'f32, 1.0'f32, 1, 0, 0, 1, 0)
  let q2 = makeClipVertex(0.25'f32, 0.25'f32, 0.0'f32, 1.0'f32, 1, 0, 0, 1, 1)
  let q3 = makeClipVertex(-0.25'f32, 0.25'f32, 0.0'f32, 1.0'f32, 1, 0, 0, 0, 1)
  submitScreenTriangle(gTiler, q0, q1, q2)
  submitScreenTriangle(gTiler, q0, q2, q3)
  let st1 = rasterizeTiles(gTiler, gFb, zmDepth16, false)
  # Exact pixel count of [-0.25, 0.25] on 256x192: width=64, height=48 -> 3072 pixels, 0 overdraw
  if st1.pixelsShaded != 3072'u32 or st1.earlyZRejects != 0'u32:
    return false

  # KAT 2: Z-buffer order-independence (near red triangle vs far green triangle)
  var hashOrderA = 14695981039346656037'u64
  var hashOrderB = 14695981039346656037'u64

  for pass in 0 ..< 2:
    resetTiles(gTiler)
    clearFramebuffer(gFb, 0xFF000000'u32, zmDepth32)
    let nearA = makeClipVertex(-0.4'f32, -0.4'f32, -0.5'f32, 1.0'f32, 1, 0, 0, 0, 0)
    let nearB = makeClipVertex(0.4'f32, -0.4'f32, -0.5'f32, 1.0'f32, 1, 0, 0, 1, 0)
    let nearC = makeClipVertex(0.0'f32, 0.5'f32, -0.5'f32, 1.0'f32, 1, 0, 0, 0.5, 1)

    let farA = makeClipVertex(-0.5'f32, -0.2'f32, 0.2'f32, 1.0'f32, 0, 1, 0, 0, 0)
    let farB = makeClipVertex(0.5'f32, -0.2'f32, 0.2'f32, 1.0'f32, 0, 1, 0, 1, 0)
    let farC = makeClipVertex(0.0'f32, 0.6'f32, 0.2'f32, 1.0'f32, 0, 1, 0, 0.5, 1)

    if pass == 0:
      submitScreenTriangle(gTiler, nearA, nearB, nearC)
      submitScreenTriangle(gTiler, farA, farB, farC)
    else:
      submitScreenTriangle(gTiler, farA, farB, farC)
      submitScreenTriangle(gTiler, nearA, nearB, nearC)

    discard rasterizeTiles(gTiler, gFb, zmDepth32, false)
    for i in 0 ..< (ScreenW * ScreenH):
      if pass == 0:
        hashOrderA = fnv1a64U32(hashOrderA, gFb.color[i])
      else:
        hashOrderB = fnv1a64U32(hashOrderB, gFb.color[i])

  if hashOrderA != hashOrderB:
    return false

  true

proc benchmark*(): uint64 {.exportc.} =
  initProceduralTexture()
  if not verifyKATs():
    return 0xDEAD0001'u64

  buildTorus(gTorus, 1.15'f32, 0.42'f32, 24, 16)
  buildSphere(gSphere, 0.65'f32, 16, 24)
  buildTerrain(gTerrain, 22, 5.2'f32)

  let proj = mat4Perspective(0.95'f32, float32(ScreenW) / float32(ScreenH), 0.5'f32, 30.0'f32)
  var checksum = 14695981039346656037'u64

  for frame in 0 ..< 6:
    let mode = if (frame and 1) == 0: zmDepth16 else: zmDepth32
    resetTiles(gTiler)
    clearFramebuffer(gFb, 0xFF201810'u32, mode)

    let orbit = float32(frame) * 0.55'f32
    let eye = vec3(cCosf(orbit) * 4.2'f32, 1.65'f32 + 0.35'f32 * cSinf(orbit * 2.0'f32), cSinf(orbit) * 4.2'f32)
    let view = mat4LookAt(eye, vec3(0.0'f32, -0.25'f32, 0.0'f32), vec3(0.0'f32, 1.0'f32, 0.0'f32))
    let vp = mat4Mul(proj, view)

    # 1. Rotating torus
    let mTorus = mat4Mul(mat4Translate(-0.75'f32, 0.25'f32, 0.0'f32),
                         mat4Mul(mat4RotateY(orbit * 1.4'f32), mat4RotateX(0.65'f32 + orbit * 0.5'f32)))
    submitMesh(gTiler, gTorus, mat4Mul(vp, mTorus), mTorus)

    # 2. Orbiting sphere
    let mSphere = mat4Translate(1.10'f32, 0.35'f32 + 0.25'f32 * cSinf(orbit), -0.45'f32)
    submitMesh(gTiler, gSphere, mat4Mul(vp, mSphere), mSphere)

    # 3. Displaced terrain floor
    let mTerrain = mat4Identity()
    submitMesh(gTiler, gTerrain, vp, mTerrain)

    let st = rasterizeTiles(gTiler, gFb, mode, true)
    checksum = fnv1a64U32(checksum, st.pixelsShaded)
    checksum = fnv1a64U32(checksum, st.earlyZRejects)
    checksum = fnv1a64U32(checksum, st.tilesVisited)

    # Fold framebuffer color & depth samples across entire frame
    var p = 0'i32
    while p < ScreenW * ScreenH:
      checksum = fnv1a64U32(checksum, gFb.color[p])
      if mode == zmDepth16:
        checksum = fnv1a64U32(checksum, uint32(gFb.z16[p]))
      else:
        checksum = fnv1a64U32(checksum, gFb.z32[p])
      p += 7

  checksum
