{.push checks: off.}

const
  N_FFT* = 512
  LOG2_FFT* = 9
  N_BINS* = (N_FFT div 2) + 1
  N_BINS_PAD* = 260
  HOP_LEN* = 256
  SAMPLE_RATE* = 44100.0'f32
  TAU_F32* = 6.28318530717958647692'f32

proc sinf*(x: float32): float32 {.importc: "sinf", header: "<math.h>".}
proc cosf*(x: float32): float32 {.importc: "cosf", header: "<math.h>".}
proc sqrtf*(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}
proc logf*(x: float32): float32 {.importc: "logf", header: "<math.h>".}
proc expf*(x: float32): float32 {.importc: "expf", header: "<math.h>".}

proc simdHannWindow(pcm, win, outRe, outIm: ptr float32, n: int32) {.importc: "simd_hann_window", cdecl.}
proc simdPowerMag(re, im, power, mag: ptr float32, nBinsPad: int32) {.importc: "simd_power_mag", cdecl.}

type
  TimbreFeatures* = object
    centroidHz*: float32
    spreadHz*: float32
    flatness*: float32
    rolloffHz*: float32
    flux*: float32
    crestFactor*: float32

  SpectralExtractor* = object
    win*: array[N_FFT, float32]
    bitrev*: array[N_FFT, uint16]
    twRe*: array[N_FFT div 2, float32]
    twIm*: array[N_FFT div 2, float32]
    re*: array[N_FFT, float32]
    im*: array[N_FFT, float32]
    power*: array[N_BINS_PAD, float32]
    mag*: array[N_BINS_PAD, float32]
    prevNormMag*: array[N_BINS, float32]
    cumEnergy*: array[N_BINS, float32]

proc initExtractor*(ex: var SpectralExtractor) =
  for n in 0 ..< N_FFT:
    ex.win[n] = 0.5'f32 * (1.0'f32 - cosf(TAU_F32 * float32(n) / float32(N_FFT)))
    var rev = 0
    var x = n
    for _ in 0 ..< LOG2_FFT:
      rev = (rev shl 1) or (x and 1)
      x = x shr 1
    ex.bitrev[n] = uint16(rev)

  for k in 0 ..< (N_FFT div 2):
    let ang = -TAU_F32 * float32(k) / float32(N_FFT)
    ex.twRe[k] = cosf(ang)
    ex.twIm[k] = sinf(ang)

  for k in 0 ..< N_BINS:
    ex.prevNormMag[k] = 0.0'f32
  for k in 0 ..< N_BINS_PAD:
    ex.power[k] = 0.0'f32
    ex.mag[k] = 0.0'f32

proc fftForward(ex: var SpectralExtractor) =
  for i in 0 ..< N_FFT:
    let j = int(ex.bitrev[i])
    if i < j:
      let tr = ex.re[i]
      let ti = ex.im[i]
      ex.re[i] = ex.re[j]
      ex.im[i] = ex.im[j]
      ex.re[j] = tr
      ex.im[j] = ti

  var half = 1
  var stride = N_FFT shr 1
  while half < N_FFT:
    let step = half shl 1
    var base = 0
    while base < N_FFT:
      for k in 0 ..< half:
        let twIdx = k * stride
        let wr = ex.twRe[twIdx]
        let wi = ex.twIm[twIdx]
        let ar = ex.re[base + k]
        let ai = ex.im[base + k]
        let br = ex.re[base + k + half]
        let bi = ex.im[base + k + half]
        let tr = br * wr - bi * wi
        let ti = br * wi + bi * wr
        ex.re[base + k] = ar + tr
        ex.im[base + k] = ai + ti
        ex.re[base + k + half] = ar - tr
        ex.im[base + k + half] = ai - ti
      base += step
    half = step
    stride = stride shr 1

proc extractFrame*(ex: var SpectralExtractor, pcm: ptr float32): TimbreFeatures =
  simdHannWindow(pcm, addr ex.win[0], addr ex.re[0], addr ex.im[0], int32(N_FFT))
  fftForward(ex)
  simdPowerMag(addr ex.re[0], addr ex.im[0], addr ex.power[0], addr ex.mag[0], int32(N_BINS_PAD))

  let binHz = SAMPLE_RATE / float32(N_FFT)
  var totalPower = 0.0'f32
  var weightedFreq = 0.0'f32
  var logSum = 0.0'f32
  var maxPower = 0.0'f32
  var magSqSum = 0.0'f32

  for k in 0 ..< N_BINS:
    let p = ex.power[k]
    totalPower += p
    ex.cumEnergy[k] = totalPower
    let f = float32(k) * binHz
    weightedFreq += f * p
    logSum += logf(p + 1e-12'f32)
    if p > maxPower:
      maxPower = p
    magSqSum += p

  let safeTotal = if totalPower > 1e-12'f32: totalPower else: 1e-12'f32
  let centroid = weightedFreq / safeTotal

  var spreadAcc = 0.0'f32
  for k in 0 ..< N_BINS:
    let df = float32(k) * binHz - centroid
    spreadAcc += df * df * ex.power[k]
  let spread = sqrtf(spreadAcc / safeTotal)

  let meanPower = safeTotal / float32(N_BINS)
  let geoMean = expf(logSum / float32(N_BINS))
  let flatness = geoMean / (meanPower + 1e-12'f32)
  let crest = maxPower / (meanPower + 1e-12'f32)

  # Spectral rolloff at 85% cumulative energy with linear sub-bin interpolation
  let targetE = 0.85'f32 * totalPower
  var rolloffHz = float32(N_BINS - 1) * binHz
  for k in 0 ..< N_BINS:
    if ex.cumEnergy[k] >= targetE:
      if k > 0:
        let prevE = ex.cumEnergy[k - 1]
        let denom = ex.cumEnergy[k] - prevE
        let frac = if denom > 1e-12'f32: (targetE - prevE) / denom else: 0.0'f32
        rolloffHz = (float32(k - 1) + frac) * binHz
      else:
        rolloffHz = 0.0'f32
      break

  # Half-wave rectified L2 spectral flux on L2-normalized magnitudes
  let invMagNorm = 1.0'f32 / (sqrtf(magSqSum) + 1e-12'f32)
  var fluxAcc = 0.0'f32
  for k in 0 ..< N_BINS:
    let nm = ex.mag[k] * invMagNorm
    let diff = nm - ex.prevNormMag[k]
    if diff > 0.0'f32:
      fluxAcc += diff * diff
    ex.prevNormMag[k] = nm

  TimbreFeatures(
    centroidHz: centroid,
    spreadHz: spread,
    flatness: flatness,
    rolloffHz: rolloffHz,
    flux: sqrtf(fluxAcc),
    crestFactor: crest,
  )
