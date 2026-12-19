import std/math
import shadowvol

proc glorp_heap_reset() {.importc.}

var
  gScene: ShadowScene

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc verifyKats(s: var ShadowScene, h: var uint64): bool =
  # KAT 1: Every winged edge of closed 2-manifold occluders must have two valid adjacent faces
  if s.numEdges == 0:
    return false
  for ei in 0 ..< s.numEdges:
    if s.edges[ei].triA < 0 or s.edges[ei].triB < 0:
      return false

  # KAT 2: Carmack's Reverse invariance: placing camera inside shadow volume behind box still detects non-zero stencil
  let lightPos = v3(0.0, 2.2, -3.5)
  let camInside = v3(-1.35, -0.35, 1.35)
  let camTarget = v3(-1.35, -0.85, 3.0)
  let proj = mat4Perspective(52.0'f32 * float32(PI) / 180.0'f32, float32(FbW) / float32(FbH), 0.3'f32, 30.0'f32)
  let vp = mat4Mul(proj, mat4LookAt(camInside, camTarget, v3(0, 1, 0)))

  s.buildShadowVolume(lightPos)
  s.renderCarmackReverse(camInside, lightPos, vp)
  if s.stats.silhouetteEdges < 6 or s.stats.shadowedPixels == 0:
    return false

  h = fnv64(h, uint64(s.numEdges))
  h = fnv64(h, uint64(s.stats.shadowedPixels))
  true

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  buildScene(gScene)

  var h = 14695981039346656037'u64
  if not verifyKats(gScene, h):
    return 0xDEAD0007'u64

  let lights = [
    v3(3.2, 3.8, -3.4),
    v3(-3.4, 3.4, -3.1),
  ]
  let cams = [
    v3(0.4, 2.1, -5.2),
    v3(-2.6, 2.4, -4.8),
  ]
  let target = v3(0.0, -0.2, 0.7)
  let up = v3(0.0, 1.0, 0.0)
  let proj = mat4Perspective(48.0'f32 * float32(PI) / 180.0'f32, float32(FbW) / float32(FbH), 0.4'f32, 30.0'f32)

  for f in 0 ..< 2:
    let vp = mat4Mul(proj, mat4LookAt(cams[f], target, up))
    gScene.buildShadowVolume(lights[f])
    gScene.renderCarmackReverse(cams[f], lights[f], vp)

    h = fnv64(h, uint64(gScene.stats.silhouetteEdges))
    h = fnv64(h, uint64(gScene.stats.volumeTris))
    h = fnv64(h, uint64(gScene.stats.zFailIncs))
    h = fnv64(h, uint64(gScene.stats.zFailDecs))
    h = fnv64(h, uint64(gScene.stats.shadowedPixels))
    h = fnv64(h, uint64(gScene.stats.litPixels))

    var i = 0
    while i < len(gScene.rgba):
      let v = uint64(gScene.rgba[i]) or
              (uint64(gScene.rgba[i + 1]) shl 8) or
              (uint64(gScene.rgba[i + 2]) shl 16) or
              (uint64(gScene.rgba[i + 3]) shl 24)
      h = fnv64(h, v)
      i += 4

    for si in countup(0, FbW * FbH - 1, 4):
      h = fnv64(h, uint64(uint8(gScene.stencil[si])))

  h
