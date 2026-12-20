import metaballs

proc glorp_heap_reset() {.importc.}

var
  gScene: MetaballField

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  initScene(gScene)
  gScene.contourSegments = 0
  gScene.contourLengthQ8 = 0

  var h = 14695981039346656037'u64

  for frame in 0 ..< 5:
    stepBalls(gScene, 1.5'f32)
    evalAndShade(gScene)
    extractMarchingSquares(gScene)
    h = fnv64(h, uint64(gScene.contourSegments))
    h = fnv64(h, uint64(gScene.contourLengthQ8))
    # Sample frame pixels into hash
    var i = 0
    while i < len(gScene.rgba):
      let v = uint64(gScene.rgba[i]) or
              (uint64(gScene.rgba[i + 1]) shl 8) or
              (uint64(gScene.rgba[i + 2]) shl 16) or
              (uint64(gScene.rgba[i + 3]) shl 24)
      h = fnv64(h, v)
      i += 16

  # Full hash of final frame
  for i in 0 ..< len(gScene.rgba):
    h = fnv64(h, uint64(gScene.rgba[i]))

  result = h
