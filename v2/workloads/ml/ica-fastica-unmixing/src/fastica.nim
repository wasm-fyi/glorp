{.push checks: off.}

import linalg

const
  NUM_CH* = 6
  NUM_SAMP* = 1024

proc sinf(x: float32): float32 {.importc, header: "<math.h>".}
proc fabsf(x: float32): float32 {.importc, header: "<math.h>".}
proc sqrtf(x: float32): float32 {.importc, header: "<math.h>".}

proc ica_simd_center_and_cov*(X, cov: ptr float32, C, N: cint) {.importc.}
proc ica_simd_matmul_cn*(M, X, Y: ptr float32, C, N: cint) {.importc.}
proc ica_simd_logcosh_step*(W, Z, W_new, U_buf: ptr float32, C, N: cint, alpha: float32) {.importc.}
proc ica_simd_kurtosis_step*(W, Z, W_new, U_buf: ptr float32, C, N: cint) {.importc.}

proc splitmix64*(s_in: uint64): uint64 {.inline.} =
  var s = s_in + 0x9e3779b97f4a7c15'u64
  s = (s xor (s shr 30)) * 0xbf58476d1ce4e5b9'u64
  s = (s xor (s shr 27)) * 0x94d049bb133111eb'u64
  s xor (s shr 31)

# Synthesize 6 independent zero-mean unit-variance non-Gaussian source signals.
proc synthesizeSources*(S: var seq[float32]) =
  for t in 0 ..< NUM_SAMP:
    let x = float32(t) / float32(NUM_SAMP)
    # 1. Sawtooth wave
    let ph0 = (x * 7.0'f32)
    S[0 * NUM_SAMP + t] = (ph0 - float32(int(ph0))) * 2.0'f32 - 1.0'f32
    # 2. Sub-Gaussian square-like clipped sine
    let s1 = sinf(2.0'f32 * 3.14159265'f32 * 11.0'f32 * x + 0.4'f32)
    S[1 * NUM_SAMP + t] = if s1 >= 0.0'f32: 1.0'f32 else: -1.0'f32
    # 3. Triangle wave
    let ph2 = (x * 17.0'f32)
    let frac2 = ph2 - float32(int(ph2))
    S[2 * NUM_SAMP + t] = if frac2 < 0.5'f32: 4.0'f32 * frac2 - 1.0'f32 else: 3.0'f32 - 4.0'f32 * frac2
    # 4. Super-Gaussian amplitude-modulated sparse pulse
    let env = sinf(2.0'f32 * 3.14159265'f32 * 5.0'f32 * x)
    S[3 * NUM_SAMP + t] = env * env * env * sinf(2.0'f32 * 3.14159265'f32 * 29.0'f32 * x)
    # 5. FM chirp
    let f_inst = 3.0'f32 + 18.0'f32 * x
    S[4 * NUM_SAMP + t] = sinf(2.0'f32 * 3.14159265'f32 * f_inst * x)
    # 6. Quasi-periodic rectified beat
    let b = sinf(2.0'f32 * 3.14159265'f32 * 13.0'f32 * x) * sinf(2.0'f32 * 3.14159265'f32 * 23.0'f32 * x + 1.1'f32)
    S[5 * NUM_SAMP + t] = b * b * (if b >= 0.0'f32: 1.0'f32 else: -1.0'f32)

  # Normalize each source to exact zero mean and unit variance
  for i in 0 ..< NUM_CH:
    var sum = 0.0'f32
    for t in 0 ..< NUM_SAMP:
      sum += S[i * NUM_SAMP + t]
    let mean = sum / float32(NUM_SAMP)
    var sq = 0.0'f32
    for t in 0 ..< NUM_SAMP:
      let d = S[i * NUM_SAMP + t] - mean
      S[i * NUM_SAMP + t] = d
      sq += d * d
    let invStd = 1.0'f32 / sqrtf(sq / float32(NUM_SAMP))
    for t in 0 ..< NUM_SAMP:
      S[i * NUM_SAMP + t] *= invStd

proc buildMixingMatrix*(seed: uint64): seq[float32] =
  result = newSeq[float32](NUM_CH * NUM_CH)
  var rng = seed
  for i in 0 ..< NUM_CH:
    for j in 0 ..< NUM_CH:
      rng = splitmix64(rng)
      let u = float32(rng and 0xFFFF'u64) / 65536.0'f32 * 2.0'f32 - 1.0'f32
      result[i * NUM_CH + j] = u * 0.65'f32 + (if i == j: 1.15'f32 else: 0.0'f32)

proc symmetricDecorrelate*(W: var seq[float32]) =
  var wwt = newSeq[float32](NUM_CH * NUM_CH)
  var invSqrt = newSeq[float32](NUM_CH * NUM_CH)
  var W_orth = newSeq[float32](NUM_CH * NUM_CH)
  matmulCT(W, W, wwt, NUM_CH)
  symmetricInvSqrt(wwt, invSqrt, NUM_CH)
  matmulCC(invSqrt, W, W_orth, NUM_CH)
  for i in 0 ..< NUM_CH * NUM_CH:
    W[i] = W_orth[i]

proc runFastICA*(
  Z: seq[float32],
  useKurtosis: bool,
  seed: uint64,
  S_rec: var seq[float32],
  W_out: var seq[float32],
): int =
  var W = newSeq[float32](NUM_CH * NUM_CH)
  var rng = seed
  for i in 0 ..< NUM_CH * NUM_CH:
    rng = splitmix64(rng)
    W[i] = float32(rng and 0xFFFF'u64) / 65536.0'f32 * 2.0'f32 - 1.0'f32
  symmetricDecorrelate(W)

  var W_new = newSeq[float32](NUM_CH * NUM_CH)
  var U_buf = newSeq[float32](NUM_CH * NUM_SAMP)
  var iters = 0

  for it in 0 ..< 60:
    iters = it + 1
    if useKurtosis:
      ica_simd_kurtosis_step(addr W[0], unsafeAddr Z[0], addr W_new[0], addr U_buf[0], cint(NUM_CH), cint(NUM_SAMP))
    else:
      ica_simd_logcosh_step(addr W[0], unsafeAddr Z[0], addr W_new[0], addr U_buf[0], cint(NUM_CH), cint(NUM_SAMP), 1.0'f32)
    symmetricDecorrelate(W_new)

    # Check symmetric convergence: max_i |1 - |<w_new_i, w_i>||
    var maxLim = 0.0'f32
    for i in 0 ..< NUM_CH:
      var dot = 0.0'f32
      for k in 0 ..< NUM_CH:
        dot += W_new[i * NUM_CH + k] * W[i * NUM_CH + k]
      let diff = fabsf(1.0'f32 - fabsf(dot))
      if diff > maxLim:
        maxLim = diff

    for i in 0 ..< NUM_CH * NUM_CH:
      W[i] = W_new[i]

    if maxLim < 1e-5'f32:
      break

  ica_simd_matmul_cn(addr W[0], unsafeAddr Z[0], addr S_rec[0], cint(NUM_CH), cint(NUM_SAMP))
  W_out = W
  iters

# Verify that every true source correlates strongly (> 0.90) with a distinct recovered component.
proc minMatchedCorrelation*(S_true, S_rec: seq[float32]): float32 =
  var used: array[NUM_CH, bool]
  var minCorr = 1.0'f32
  for i in 0 ..< NUM_CH:
    var bestJ = -1
    var bestC = -1.0'f32
    for j in 0 ..< NUM_CH:
      if used[j]: continue
      var dot = 0.0'f32
      var n1 = 0.0'f32
      var n2 = 0.0'f32
      for t in 0 ..< NUM_SAMP:
        let a = S_true[i * NUM_SAMP + t]
        let b = S_rec[j * NUM_SAMP + t]
        dot += a * b
        n1 += a * a
        n2 += b * b
      let c = fabsf(dot) / sqrtf(n1 * n2 + 1e-12'f32)
      if c > bestC:
        bestC = c
        bestJ = j
    if bestJ >= 0:
      used[bestJ] = true
    if bestC < minCorr:
      minCorr = bestC
  minCorr
