{.push checks: off.}

import linalg
import fastica

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc runICA(): uint64 =
  var S = newSeq[float32](NUM_CH * NUM_SAMP)
  synthesizeSources(S)

  let A = buildMixingMatrix(0x4641535449434131'u64)
  var X = newSeq[float32](NUM_CH * NUM_SAMP)
  ica_simd_matmul_cn(unsafeAddr A[0], addr S[0], addr X[0], cint(NUM_CH), cint(NUM_SAMP))

  # Center X and compute covariance matrix
  var cov = newSeq[float32](NUM_CH * NUM_CH)
  ica_simd_center_and_cov(addr X[0], addr cov[0], cint(NUM_CH), cint(NUM_SAMP))

  # Compute ZCA whitening matrix K = Cov^{-1/2} and whiten Z = K * X
  var K = newSeq[float32](NUM_CH * NUM_CH)
  symmetricInvSqrt(cov, K, NUM_CH)

  var Z = newSeq[float32](NUM_CH * NUM_SAMP)
  ica_simd_matmul_cn(addr K[0], addr X[0], addr Z[0], cint(NUM_CH), cint(NUM_SAMP))

  var S_logcosh = newSeq[float32](NUM_CH * NUM_SAMP)
  var W_logcosh = newSeq[float32](NUM_CH * NUM_CH)
  let itersLog = runFastICA(Z, false, 0x1122334455667788'u64, S_logcosh, W_logcosh)

  let corrLog = minMatchedCorrelation(S, S_logcosh)
  if corrLog < 0.90'f32:
    return 0xDEAD0001'u64 or uint64(int32(corrLog * 10000.0'f32))

  var S_kurt = newSeq[float32](NUM_CH * NUM_SAMP)
  var W_kurt = newSeq[float32](NUM_CH * NUM_CH)
  let itersKurt = runFastICA(Z, true, 0x8877665544332211'u64, S_kurt, W_kurt)

  let corrKurt = minMatchedCorrelation(S, S_kurt)
  if corrKurt < 0.85'f32:
    return 0xDEAD0002'u64 or uint64(int32(corrKurt * 10000.0'f32))

  var h = 14695981039346656037'u64
  h = fnv1a64(h, uint64(itersLog))
  h = fnv1a64(h, uint64(itersKurt))
  h = fnv1a64(h, uint64(int32(corrLog * 100000.0'f32)))
  h = fnv1a64(h, uint64(int32(corrKurt * 100000.0'f32)))
  for i in 0 ..< NUM_CH * NUM_CH:
    h = fnv1a64(h, uint64(int32(W_logcosh[i] * 100000.0'f32)))
    h = fnv1a64(h, uint64(int32(W_kurt[i] * 100000.0'f32)))
  for i in countup(0, S_logcosh.len - 1, 16):
    h = fnv1a64(h, uint64(int32(S_logcosh[i] * 10000.0'f32)))
    h = fnv1a64(h, uint64(int32(S_kurt[i] * 10000.0'f32)))
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  runICA()
