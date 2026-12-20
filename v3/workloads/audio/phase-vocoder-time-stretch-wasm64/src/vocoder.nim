{.push checks: off.}

import math_dsp
import fft

const
  HOP_ANA* = 256
  MAX_IN_SAMPLES* = 8192
  MAX_OUT_SAMPLES* = 14336
  MAX_PEAKS* = 128

type
  VocoderStats* = object
    framesProcessed*: uint32
    totalPeaks*: uint32
    transientResets*: uint32
    outLen*: int32

  PhaseVocoder* = object
    plan*: FftPlan
    win*: array[N_FFT, float32]
    omega*: array[N_BINS, float32]
    # Per-frame FFT & polar state
    re*: array[N_FFT, float32]
    im*: array[N_FFT, float32]
    mag*: array[N_BINS, float32]
    prevMag*: array[N_BINS, float32]
    phiAna*: array[N_BINS, float32]
    prevPhiAna*: array[N_BINS, float32]
    phiSyn*: array[N_BINS, float32]
    prevPhiSyn*: array[N_BINS, float32]
    rotDelta*: array[N_BINS, float32]
    # Laroche-Dolson peak-identity map
    peaks*: array[MAX_PEAKS, int16]
    ownerPeak*: array[N_BINS, int16]
    normAcc*: array[MAX_OUT_SAMPLES, float32]

proc initVocoder*(v: var PhaseVocoder) =
  initFftPlan(v.plan)
  # Periodic Hann window
  for n in 0 ..< N_FFT:
    v.win[n] = 0.5'f32 * (1.0'f32 - cosf(TAU_F32 * float32(n) / float32(N_FFT)))
  for k in 0 ..< N_BINS:
    v.omega[k] = TAU_F32 * float32(k) / float32(N_FFT)

proc resetState*(v: var PhaseVocoder, outLen: int32) =
  for k in 0 ..< N_BINS:
    v.prevMag[k] = 0.0'f32
    v.prevPhiAna[k] = 0.0'f32
    v.prevPhiSyn[k] = 0.0'f32
    v.rotDelta[k] = 0.0'f32
    v.ownerPeak[k] = 0'i16
  let nLim = if outLen > MAX_OUT_SAMPLES: MAX_OUT_SAMPLES else: int(outLen)
  for i in 0 ..< nLim:
    v.normAcc[i] = 0.0'f32

proc detectPeaksAndBuildROI(v: var PhaseVocoder): int32 =
  var nPeaks: int32 = 0
  var maxMag = 0.0'f32
  for k in 0 ..< N_BINS:
    if v.mag[k] > maxMag:
      maxMag = v.mag[k]
  let thresh = maxMag * 0.002'f32

  for k in 2 ..< (N_BINS - 2):
    let m = v.mag[k]
    if m > thresh and m >= v.mag[k - 1] and m > v.mag[k + 1] and
       m >= v.mag[k - 2] and m > v.mag[k + 2]:
      if nPeaks < MAX_PEAKS:
        v.peaks[nPeaks] = int16(k)
        inc nPeaks

  if nPeaks == 0:
    v.peaks[0] = 0'i16
    nPeaks = 1
    for k in 0 ..< N_BINS:
      v.ownerPeak[k] = 0'i16
    return nPeaks

  # Assign each bin k to nearest spectral peak (Voronoi midpoint boundaries)
  var pIdx: int32 = 0
  for k in 0 ..< N_BINS:
    while pIdx + 1 < nPeaks:
      let pCur = int(v.peaks[pIdx])
      let pNext = int(v.peaks[pIdx + 1])
      let mid = (pCur + pNext) shr 1
      if k > mid:
        inc pIdx
      else:
        break
    v.ownerPeak[k] = v.peaks[pIdx]
  nPeaks

proc timeStretch*(
    v: var PhaseVocoder,
    inPcm: ptr float32,
    inLen: int32,
    hopSyn: int32,
    phaseLock: bool,
    outPcm: ptr float32
): VocoderStats =
  var stats: VocoderStats
  let estOut = ((inLen - N_FFT) div HOP_ANA) * hopSyn + N_FFT + 4
  let outLen = if estOut > MAX_OUT_SAMPLES: int32(MAX_OUT_SAMPLES) else: estOut
  stats.outLen = outLen

  let outArr = cast[ptr UncheckedArray[float32]](outPcm)
  let inArr = cast[ptr UncheckedArray[float32]](inPcm)
  for i in 0 ..< outLen:
    outArr[i] = 0.0'f32
  resetState(v, outLen)

  var inPos: int32 = 0
  var outPos: int32 = 0
  var frameIdx: uint32 = 0

  while inPos + N_FFT <= inLen and outPos + N_FFT <= outLen:
    simdApplyWindow(addr inArr[inPos], addr v.win[0], addr v.re[0], addr v.im[0], int32(N_FFT))
    fftComplex(v.plan, v.re, v.im, false)

    # Polar conversion + spectral flux for transient detection
    var fluxPos = 0.0'f32
    var totalE = 0.0'f32
    for k in 0 ..< N_BINS:
      let r = v.re[k]
      let m_im = v.im[k]
      let m = sqrtf(r * r + m_im * m_im)
      v.mag[k] = m
      v.phiAna[k] = atan2Approx(m_im, r)
      let df = m - v.prevMag[k]
      if df > 0.0'f32:
        fluxPos += df
      totalE += m

    let isTransient = (frameIdx > 0'u32) and (totalE > 1e-3'f32) and (fluxPos > totalE * 0.62'f32)

    if frameIdx == 0'u32 or isTransient:
      if isTransient:
        inc stats.transientResets
      for k in 0 ..< N_BINS:
        v.phiSyn[k] = v.phiAna[k]
        v.rotDelta[k] = 0.0'f32
    elif phaseLock:
      let nPeaks = detectPeaksAndBuildROI(v)
      stats.totalPeaks += uint32(nPeaks)

      # Horizontal phase propagation at spectral peaks only
      for p in 0 ..< nPeaks:
        let pk = int(v.peaks[p])
        let expected = v.omega[pk] * float32(HOP_ANA)
        let dPhi = princarg(v.phiAna[pk] - v.prevPhiAna[pk] - expected)
        let instFreq = v.omega[pk] + dPhi / float32(HOP_ANA)
        let ps = princarg(v.prevPhiSyn[pk] + instFreq * float32(hopSyn))
        v.phiSyn[pk] = ps
        v.rotDelta[pk] = princarg(ps - v.phiAna[pk])

      # Vertical identity phase-locking across each peak's ROI
      for k in 0 ..< N_BINS:
        let pk = int(v.ownerPeak[k])
        v.phiSyn[k] = princarg(v.phiAna[k] + v.rotDelta[pk])
    else:
      # Standard bin-by-bin phase vocoder (for non-locked comparison)
      for k in 0 ..< N_BINS:
        let expected = v.omega[k] * float32(HOP_ANA)
        let dPhi = princarg(v.phiAna[k] - v.prevPhiAna[k] - expected)
        let instFreq = v.omega[k] + dPhi / float32(HOP_ANA)
        v.phiSyn[k] = princarg(v.prevPhiSyn[k] + instFreq * float32(hopSyn))

    for k in 0 ..< N_BINS:
      v.prevMag[k] = v.mag[k]
      v.prevPhiAna[k] = v.phiAna[k]
      v.prevPhiSyn[k] = v.phiSyn[k]

    # Reconstruct Hermitian-symmetric spectrum for real IFFT
    v.re[0] = v.mag[0] * cosf(v.phiSyn[0])
    v.im[0] = 0.0'f32
    for k in 1 ..< (N_FFT div 2):
      let rk = v.mag[k] * cosf(v.phiSyn[k])
      let ik = v.mag[k] * sinf(v.phiSyn[k])
      v.re[k] = rk
      v.im[k] = ik
      v.re[N_FFT - k] = rk
      v.im[N_FFT - k] = -ik
    let nyq = N_FFT div 2
    v.re[nyq] = v.mag[nyq] * cosf(v.phiSyn[nyq])
    v.im[nyq] = 0.0'f32

    fftComplex(v.plan, v.re, v.im, true)
    simdOverlapAdd(addr outArr[outPos], addr v.normAcc[outPos], addr v.re[0], addr v.win[0], int32(N_FFT))

    inPos += HOP_ANA
    outPos += hopSyn
    inc frameIdx

  # WOLA window-squared normalization
  for i in 0 ..< outLen:
    if v.normAcc[i] > 1e-4'f32:
      outArr[i] /= v.normAcc[i]

  stats.framesProcessed = frameIdx
  stats

proc pitchShiftResample*(src: ptr float32, srcLen: int32, dst: ptr float32, dstLen: int32, pitchRatio: float32) =
  let s = cast[ptr UncheckedArray[float32]](src)
  let d = cast[ptr UncheckedArray[float32]](dst)
  for i in 0 ..< dstLen:
    let pos = float32(i) * pitchRatio
    let idx = int32(floorf(pos))
    let frac = pos - float32(idx)
    if idx >= 1 and idx + 2 < srcLen:
      d[i] = cubicCatmullRom(s[idx - 1], s[idx], s[idx + 1], s[idx + 2], frac)
    elif idx >= 0 and idx < srcLen:
      d[i] = s[idx]
    else:
      d[i] = 0.0'f32
