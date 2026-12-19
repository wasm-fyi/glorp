{.push checks: off.}

import descriptors

const
  NUM_FRAMES = 24
  PCM_LEN = N_FFT + (NUM_FRAMES - 1) * HOP_LEN

var
  gEx: SpectralExtractor
  gPcm: array[PCM_LEN, float32]

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc verifyKat(): uint64 =
  initExtractor(gEx)

  # 1. Pure 1000 Hz tone: narrow spectral peak, low flatness, high crest factor
  for i in 0 ..< N_FFT:
    gPcm[i] = 0.5'f32 * sinf(TAU_F32 * 1000.0'f32 * float32(i) / SAMPLE_RATE)
  let tfTone = extractFrame(gEx, addr gPcm[0])
  if tfTone.centroidHz < 920.0'f32 or tfTone.centroidHz > 1080.0'f32:
    return 0xDEAD0001'u64
  if tfTone.crestFactor < 20.0'f32 or tfTone.flatness > 0.15'f32:
    return 0xDEAD0002'u64

  # 2. Broadband white noise: high flatness, centroid near Nyquist/2, high spectral flux from tone -> noise
  var rng = 0x123456789ABCDEF0'u64
  for i in 0 ..< N_FFT:
    let u = float32(int32(splitmix64(rng) shr 40)) / 8388608.0'f32 - 1.0'f32
    gPcm[i] = 0.4'f32 * u
  let tfNoise = extractFrame(gEx, addr gPcm[0])
  if tfNoise.flatness < 0.35'f32 or tfNoise.centroidHz < 7500.0'f32 or tfNoise.flux < 0.3'f32:
    return 0xDEAD0003'u64

  0'u64

proc synthMirCorpus(seed: uint64) =
  var rng = seed
  for i in 0 ..< PCM_LEN:
    let t = float32(i) / SAMPLE_RATE
    let progress = float32(i) / float32(PCM_LEN)
    # Evolving musical timbre: warm low harmonic -> bright sawtooth + noise burst
    let f0 = 180.0'f32 + 260.0'f32 * progress
    var s = 0.35'f32 * sinf(TAU_F32 * f0 * t)
    for k in 2 .. 7:
      let amp = (0.28'f32 / float32(k)) * (0.2'f32 + 0.8'f32 * progress)
      s += amp * sinf(TAU_F32 * f0 * float32(k) * t)
    # Transient snare-like noise burst in middle third
    if i >= PCM_LEN div 3 and i < (PCM_LEN div 3) + 768:
      let u = float32(int32(splitmix64(rng) shr 40)) / 8388608.0'f32 - 1.0'f32
      s += 0.25'f32 * u
    gPcm[i] = s

proc benchmark*(): uint64 {.exportc.} =
  let kat = verifyKat()
  if kat != 0'u64:
    return kat

  var h = 14695981039346656037'u64
  for pass in 0'u64 ..< 3'u64:
    initExtractor(gEx)
    synthMirCorpus(0x9e3779b97f4a7c15'u64 xor (pass * 0xbf58476d1ce4e5b9'u64))
    for f in 0 ..< NUM_FRAMES:
      let tf = extractFrame(gEx, addr gPcm[f * HOP_LEN])
      # Quantize descriptors via int16/int8 sign extension into deterministic digest
      let qc = int32(int16(tf.centroidHz * 2.0'f32))
      let qs = int32(int16(tf.spreadHz * 2.0'f32))
      let qr = int32(int16(tf.rolloffHz * 1.0'f32))
      let qf = int32(int16(tf.flatness * 10000.0'f32))
      let qx = int32(int16(tf.flux * 10000.0'f32))
      let qk = int32(int16(tf.crestFactor * 100.0'f32))
      h = fnv1a64(h, uint64(uint32(qc)) or (uint64(uint32(qs)) shl 32))
      h = fnv1a64(h, uint64(uint32(qr)) or (uint64(uint32(qf)) shl 32))
      h = fnv1a64(h, uint64(uint32(qx)) or (uint64(uint32(qk)) shl 32))

  h
