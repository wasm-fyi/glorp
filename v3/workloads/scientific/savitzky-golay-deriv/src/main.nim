import savgol

proc mix64(h: uint64, v: uint64): uint64 =
  var x = (h xor v) * 1099511628211'u64
  x = x xor (x shr 29)
  x

proc quantizeToBytes(arr: openArray[float64], scale: float64, dst: var seq[uint8]) =
  for i in 0 ..< arr.len:
    let q = int64(arr[i] * scale)
    let u = cast[uint64](q)
    for b in 0 ..< 8:
      dst.add(uint8((u shr (b * 8)) and 0xFF'u64))

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  # Build Vandermonde least-squares Savitzky-Golay kernels for d = 0, 1, 2
  let kSmooth = computeSavitzkyGolayKernel(4, 3, 0)  # 9-pt cubic smoother
  let kDeriv1 = computeSavitzkyGolayKernel(5, 3, 1)  # 11-pt cubic 1st derivative
  let kDeriv2 = computeSavitzkyGolayKernel(7, 4, 2)  # 15-pt quartic 2nd derivative

  let mErr0 = verifyKernelMoments(kSmooth)
  let mErr1 = verifyKernelMoments(kDeriv1)
  let mErr2 = verifyKernelMoments(kDeriv2)

  var acc = 0xcbf29ce484222325'u64
  acc = mix64(acc, uint64(if mErr0 < 1e-10 and mErr1 < 1e-10 and mErr2 < 1e-10: 1 else: 0))

  var clean: array[SPEC_LEN, float64]
  var noisy: array[SPEC_LEN, float64]
  var smoothed: array[SPEC_LEN, float64]
  var d1: array[SPEC_LEN, float64]
  var d2: array[SPEC_LEN, float64]

  var digestBuf = newSeqOfCap[uint8](SPEC_LEN * 24 + 64)

  for trial in 0 ..< 4:
    synthesizeSpectrum(0x9E3779B97F4A7C15'u64 + uint64(trial) * 0x10001'u64, clean, noisy)

    let h0 = sg_convolve_c(addr noisy[0], cint(SPEC_LEN), addr kSmooth.weights[0], cint(kSmooth.half), addr smoothed[0])
    let h1 = sg_convolve_c(addr noisy[0], cint(SPEC_LEN), addr kDeriv1.weights[0], cint(kDeriv1.half), addr d1[0])
    let h2 = sg_convolve_c(addr noisy[0], cint(SPEC_LEN), addr kDeriv2.weights[0], cint(kDeriv2.half), addr d2[0])
    acc = mix64(acc, h0)
    acc = mix64(acc, h1)
    acc = mix64(acc, h2)

    # Detect spectral peaks via zero-crossings of 1st derivative + negative 2nd derivative curvature
    var peakCount = 0'u64
    var peakHeightSum = 0.0
    var sseNoisy = 0.0
    var sseSmooth = 0.0

    for i in 12 ..< (SPEC_LEN - 12):
      let eNoisy = noisy[i] - clean[i]
      let eSmooth = smoothed[i] - clean[i]
      sseNoisy += eNoisy * eNoisy
      sseSmooth += eSmooth * eSmooth

      if d1[i - 1] > 0.0 and d1[i] <= 0.0 and d2[i] < -0.015 and smoothed[i] > 1.2:
        peakCount += 1'u64
        peakHeightSum += smoothed[i]

    acc = mix64(acc, peakCount)
    acc = mix64(acc, cast[uint64](int64(peakHeightSum * 1e6)))
    acc = mix64(acc, cast[uint64](int64((sseNoisy / sseSmooth) * 1e4)))

    if trial == 0:
      digestBuf.setLen(0)
      quantizeToBytes(smoothed, 1e5, digestBuf)
      quantizeToBytes(d1, 1e6, digestBuf)
      quantizeToBytes(d2, 1e6, digestBuf)
      let padLen = (digestBuf.len + 15) and (not 15)
      while digestBuf.len < padLen:
        digestBuf.add(0'u8)
      let rh = sg_relaxed_hash_bytes(addr digestBuf[0], cint(digestBuf.len), acc)
      acc = mix64(acc, rh)

  acc
