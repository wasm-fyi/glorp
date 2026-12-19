{.push checks: off.}

import math_dsp
import fft
import vocoder

proc synthVocoderCorpus*(pcm: ptr float32, len: int32, seed: uint64) =
  let arr = cast[ptr UncheckedArray[float32]](pcm)
  let sr = 44100.0'f32
  var rng = seed
  for i in 0 ..< len:
    let t = float32(i) / sr
    # Vibrato-modulated harmonic string/brass chord
    let vib = 1.0'f32 + 0.006'f32 * sinf(TAU_F32 * 5.5'f32 * t)
    let f1 = 220.0'f32 * vib
    let f2 = 329.63'f32 * vib
    var sig = 0.28'f32 * sinf(TAU_F32 * f1 * t) +
              0.16'f32 * sinf(TAU_F32 * 2.0'f32 * f1 * t) +
              0.10'f32 * sinf(TAU_F32 * 3.0'f32 * f1 * t) +
              0.22'f32 * sinf(TAU_F32 * f2 * t)
    # Sharp percussive transient every 2048 samples to trigger vertical phase-locking & onset reset
    let blk = i and 2047
    if blk < 160:
      rng = (rng + 0x9e3779b97f4a7c15'u64)
      var z = rng
      z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
      let n = (float32(int32(z shr 40)) / 8388608.0'f32) - 1.0'f32
      let env = expf(-float32(blk) / 36.0'f32)
      sig += 0.30'f32 * env * (0.6'f32 * sinf(TAU_F32 * 1850.0'f32 * t) + 0.4'f32 * n)
    arr[i] = sig

proc verifyVocoderKat*(v: var PhaseVocoder, inPcm, tmpPcm: ptr float32): uint64 =
  let inArr = cast[ptr UncheckedArray[float32]](inPcm)
  let outArr = cast[ptr UncheckedArray[float32]](tmpPcm)

  # 1. Identity stretch (hopSyn = 256 = HOP_ANA) must reconstruct steady harmonic signal with high SNR
  for i in 0 ..< 4096:
    let t = float32(i) / 44100.0'f32
    inArr[i] = 0.4'f32 * sinf(TAU_F32 * 440.0'f32 * t) + 0.2'f32 * cosf(TAU_F32 * 880.0'f32 * t)

  let st = timeStretch(v, inPcm, 4096, HOP_ANA, true, tmpPcm)
  if st.framesProcessed == 0'u32 or st.totalPeaks == 0'u32:
    return 0xDEAD0001'u64

  var sigPow = 0.0'f32
  var errPow = 0.0'f32
  for i in N_FFT ..< (st.outLen - N_FFT):
    let diff = outArr[i] - inArr[i]
    sigPow += inArr[i] * inArr[i]
    errPow += diff * diff

  if not (sigPow > errPow * 1000.0'f32):
    return 0xDEAD0002'u64

  # 2. Check ROI peak ownership monotonicity
  for k in 1 ..< N_BINS:
    if v.ownerPeak[k] < v.ownerPeak[k - 1]:
      return 0xDEAD0003'u64

  0'u64
