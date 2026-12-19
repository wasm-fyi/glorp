{.push checks: off.}

import forest

proc glorp_heap_reset() {.importc.}
proc xgb_simd_softmax4_batch(margins: ptr float32, probs: ptr float32, numSamples: cint, baseScore: float32) {.importc.}
proc xgb_simd_logistic_batch(margins4: ptr float32, probs: ptr float32, numSamples: cint, baseScore: float32) {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc runEval(): uint64 =
  let xgb = buildForest(0x5847424F4F535436'u64)
  let features = synthesizeFeatureMatrix(0x464541544D415431'u64)
  var margins = newSeq[float32](NUM_SAMPLES * NUM_CLASSES)
  var probs4 = newSeq[float32](NUM_SAMPLES * NUM_CLASSES)
  var probsBin = newSeq[float32](NUM_SAMPLES)

  evalForestMargins(xgb, features, margins)

  xgb_simd_softmax4_batch(addr margins[0], addr probs4[0], cint(NUM_SAMPLES), 0.15'f32)
  xgb_simd_logistic_batch(addr margins[0], addr probsBin[0], cint(NUM_SAMPLES), -0.05'f32)

  # Verify simplex probability normalization for every sample
  for s in 0 ..< NUM_SAMPLES:
    let b = s * NUM_CLASSES
    let psum = probs4[b] + probs4[b + 1] + probs4[b + 2] + probs4[b + 3]
    if psum < 0.9999'f32 or psum > 1.0001'f32:
      return 0xDEAD0001'u64 or uint64(s)
    if probsBin[s] <= 0.0'f32 or probsBin[s] >= 1.0'f32:
      return 0xDEAD0002'u64 or uint64(s)

  var h = 14695981039346656037'u64
  for s in 0 ..< NUM_SAMPLES:
    let b = s * NUM_CLASSES
    var bestC = 0
    var bestP = probs4[b]
    for c in 1 ..< NUM_CLASSES:
      if probs4[b + c] > bestP:
        bestP = probs4[b + c]
        bestC = c
    h = fnv1a64(h, uint64(bestC))
    h = fnv1a64(h, uint64(int32(bestP * 1000000.0'f32)))
    h = fnv1a64(h, uint64(int32(probsBin[s] * 1000000.0'f32)))
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  runEval()
