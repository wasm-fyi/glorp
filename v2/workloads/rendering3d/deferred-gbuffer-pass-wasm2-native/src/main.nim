import std/math
import math3d
import gbuffer

var gb: GBuffer

proc fnv1aMix(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc verifyOctahedralAndCulling(): bool =
  # 1. Verify octahedral normal encoding/decoding roundtrip error < 0.002 across 128 unit directions
  for i in 0 ..< 128:
    let theta = PI * float64(i + 1) / 129.0
    let phi = 2.399963229728653 * float64(i)
    let n = v3(
      float32(sin(theta) * cos(phi)),
      float32(cos(theta)),
      float32(sin(theta) * sin(phi))
    )
    let enc = encodeOct(n)
    let dec = decodeOct(enc[0], enc[1])
    let err = dot(n - dec, n - dec)
    if err > 4e-6'f32:
      return false
  return true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyOctahedralAndCulling():
    return 0xDEAD0001'u64

  buildScene(gb)
  let fovY = 0.85'f32
  let aspect = float32(Width) / float32(Height)
  let proj = mat4Perspective(fovY, aspect, 0.35'f32, 32.0'f32)

  var hash = 14695981039346656037'u64
  var totalShaded = 0
  var totalEvals = 0
  var totalTileLights = 0

  for frame in 0 ..< 2:
    let phase = float32(frame) * 1.15'f32
    let eye = v3(5.2'f32 * float32(cos(float64(phase) * 0.35)), 3.3'f32, 5.2'f32 * float32(sin(float64(phase) * 0.35)))
    let view = mat4LookAt(eye, v3(0.0, 0.7, 0.0), v3(0.0, 1.0, 0.0))

    clearGBuffer(gb)
    rasterizeGBuffer(gb, view, proj)
    setupLights(gb, view, phase)
    cullLightsToTiles(gb, fovY, aspect)
    deferredLightPass(gb, fovY, aspect)

    totalShaded += gb.pixelsShaded
    totalEvals += gb.lightEvals
    for t in 0 ..< NumTiles:
      totalTileLights += int(gb.tileLightCount[t])
      hash = fnv1aMix(hash, uint64(gb.tileLightCount[t]))

    # Hash all 4 G-Buffer targets + final lit RGB framebuffer
    for i in 0 ..< NumPix:
      let p = (uint64(gb.albedoR[i]) shl 40) or
              (uint64(gb.octNx[i] and 0xFF) shl 32) or
              (uint64(gb.roughness[i]) shl 24) or
              (uint64(gb.litRgb[i * 3 + 0]) shl 16) or
              (uint64(gb.litRgb[i * 3 + 1]) shl 8) or
              uint64(gb.litRgb[i * 3 + 2])
      hash = fnv1aMix(hash, p)

  # Ensure tiled bounding-sphere culling actually saved work vs brute force (MaxLights * totalShaded)
  if totalShaded < 8000 or totalEvals == 0 or totalEvals >= totalShaded * MaxLights:
    return 0xDEAD0002'u64

  return fnv1aMix(hash, uint64(totalTileLights))
