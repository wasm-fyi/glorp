import tables, lpc_lsf

proc silk_ltp_corr_rsimd(
  target: ptr float32,
  historyEnd: ptr float32,
  subfrLen: int32,
  minLag: int32,
  maxLag: int32,
  outCorr: ptr float32,
  outEnergy: ptr float32
) {.importc, cdecl.}

proc silk_lpc_dot16_rsimd(histRev: ptr float32, a16: ptr float32): float32 {.importc, cdecl.}

proc silk_classify_voicing_hinted(
  frameEnergy: float32,
  pitchGain: float32,
  zcr: float32,
  lsfPtr: ptr float32,
  order: int32
): int32 {.importc, cdecl.}

proc silk_quant_excite_hinted(
  resPtr: ptr float32,
  qPtr: ptr int32,
  n: int32,
  invStep: float32,
  deadzone: float32
): int32 {.importc, cdecl.}

const
  LAG_COUNT = MAX_PITCH_LAG - MIN_PITCH_LAG + 1
  TOTAL_SAMPLES = NUM_FRAMES * FRAME_LEN

type
  SilkEncoderState* = object
    prevLsf*: array[LPC_ORDER, float32]
    synthMem*: array[HIST_LEN + FRAME_LEN, float32]
    resMem*: array[HIST_LEN + FRAME_LEN, float32]
    nsMem*: array[LPC_ORDER, float32]
    decMem*: array[LPC_ORDER, float32]
    preemphMem*: float32
    deemphMem*: float32

  SilkResult* = object
    bitstream*: array[NUM_FRAMES * 128, uint8]
    bitstreamLen*: int
    snrDb*: float32
    voicedFrames*: int
    nonzeroPulses*: int

var
  gInputSpeech*: array[TOTAL_SAMPLES, float32]
  gReconSpeech*: array[TOTAL_SAMPLES, float32]
  gState*: SilkEncoderState
  gResult*: SilkResult

proc resetEncoderState*() =
  for i in 0 ..< LPC_ORDER:
    gState.prevLsf[i] = gLsfMean[i]
    gState.nsMem[i] = 0.0'f32
    gState.decMem[i] = 0.0'f32
  for i in 0 ..< HIST_LEN + FRAME_LEN:
    gState.synthMem[i] = 0.0'f32
    gState.resMem[i] = 0.0'f32
  gState.preemphMem = 0.0'f32
  gState.deemphMem = 0.0'f32
  gResult.bitstreamLen = 0
  gResult.snrDb = 0.0'f32
  gResult.voicedFrames = 0
  gResult.nonzeroPulses = 0

# Generate 24 frames (480 ms) of deterministic voiced vowels, pitch glide, and fricative speech
proc synthesizeSpeechCorpus*() =
  var rng = 0x517cc1b7'u32
  var glottalPhase = 0.0'f32

  for n in 0 ..< TOTAL_SAMPLES:
    rng = rng xor (rng shl 13)
    rng = rng xor (rng shr 17)
    rng = rng xor (rng shl 5)
    let noise = float32(int32(rng and 0xffff'u32) - 32768) / 32768.0'f32

    let seg = (n * 4) div TOTAL_SAMPLES
    let t = float32(n) / float32(SAMPLE_RATE)

    if seg == 2:
      # Unvoiced fricative /s/ burst (band-limited noise, zero pitch)
      let prevN = if n > 0: gInputSpeech[n - 1] else: 0.0'f32
      gInputSpeech[n] = 0.22'f32 * noise - 0.12'f32 * prevN
    else:
      # Voiced pitch contour (115 Hz -> 185 Hz)
      let f0 = if seg == 0: 120.0'f32 elif seg == 1: 115.0'f32 + 120.0'f32 * (t - 0.12'f32) else: 148.0'f32
      glottalPhase += f0 / float32(SAMPLE_RATE)
      if glottalPhase >= 1.0'f32: glottalPhase -= 1.0'f32

      # Rosenberg-like glottal pulse + 3 formant resonances
      let glot = c_sinf(2.0'f32 * PI_F32 * glottalPhase) +
                 0.55'f32 * c_sinf(4.0'f32 * PI_F32 * glottalPhase) +
                 0.30'f32 * c_sinf(6.0'f32 * PI_F32 * glottalPhase)
      let f1 = if seg == 0: 720.0'f32 elif seg == 1: 420.0'f32 else: 550.0'f32
      let f2 = if seg == 0: 1220.0'f32 elif seg == 1: 2150.0'f32 else: 1650.0'f32
      let f3 = 2650.0'f32
      let vowel = 0.45'f32 * c_sinf(2.0'f32 * PI_F32 * f1 * t) * (0.6'f32 + 0.4'f32 * glot) +
                  0.28'f32 * c_sinf(2.0'f32 * PI_F32 * f2 * t) * (0.6'f32 + 0.4'f32 * glot) +
                  0.14'f32 * c_sinf(2.0'f32 * PI_F32 * f3 * t)
      gInputSpeech[n] = 0.45'f32 * vowel + 0.20'f32 * glot + 0.015'f32 * noise

proc encodeAndDecodeAllFrames*() =
  var winBuf: array[FRAME_LEN, float32]
  var aRaw: array[LPC_ORDER, float32]
  var aQuant: array[LPC_ORDER, float32]
  var aWeight1: array[LPC_ORDER, float32]
  var aWeight2: array[LPC_ORDER, float32]
  var lsfRaw: array[LPC_ORDER, float32]
  var lsfQuant: array[LPC_ORDER, float32]

  var corrBuf: array[LAG_COUNT, float32]
  var energyBuf: array[LAG_COUNT, float32]
  var lpcRes: array[FRAME_LEN, float32]
  var subRes: array[SUBFR_LEN, float32]
  var ltpPred: array[SUBFR_LEN, float32]
  var shapedRes: array[SUBFR_LEN, float32]
  var qPulses: array[SUBFR_LEN, int32]
  var preFrame: array[FRAME_LEN, float32]
  var histRev: array[LPC_ORDER, float32]

  var sigPow = 0.0'f32
  var errPow = 0.0'f32
  var bsPos = 0

  for f in 0 ..< NUM_FRAMES:
    let baseIdx = f * FRAME_LEN

    # 1. Pre-emphasis: x_pre[n] = x[n] - 0.85 * x[n-1]
    var frameEnergy = 0.0'f32
    var zcrCount = 0
    for n in 0 ..< FRAME_LEN:
      let s = gInputSpeech[baseIdx + n]
      let p = s - 0.85'f32 * gState.preemphMem
      gState.preemphMem = s
      preFrame[n] = p
      frameEnergy += p * p
      if n > 0 and ((preFrame[n] >= 0.0'f32 and preFrame[n - 1] < 0.0'f32) or
                    (preFrame[n] < 0.0'f32 and preFrame[n - 1] >= 0.0'f32)):
        inc zcrCount
    frameEnergy /= float32(FRAME_LEN)
    let zcr = float32(zcrCount) / float32(FRAME_LEN)

    # 2. LPC analysis + LSF conversion + predictive multi-stage LSF VQ
    analyzeLpcFrame(addr preFrame[0], winBuf, aRaw, lsfRaw)
    let lsfIdx = quantizeLsf(lsfRaw, gState.prevLsf, lsfQuant)
    lsfToLpc(lsfQuant, aQuant)

    # Perceptual weighting filter coefficients
    for k in 0 ..< LPC_ORDER:
      aWeight1[k] = aQuant[k] * gPerceptGamma1[k]
      aWeight2[k] = aQuant[k] * gPerceptGamma2[k]

    # 3. Compute open-loop LPC residual across frame using relaxed-SIMD dot product
    for n in 0 ..< FRAME_LEN:
      for k in 0 ..< LPC_ORDER:
        let idx = n - 1 - k
        histRev[k] = if idx >= 0: preFrame[idx] else: gState.synthMem[HIST_LEN + idx]
      let pred = silk_lpc_dot16_rsimd(addr histRev[0], addr aQuant[0])
      lpcRes[n] = preFrame[n] - pred

    # Copy residual into rolling history buffer tail for pitch lag search
    for n in 0 ..< FRAME_LEN:
      gState.resMem[HIST_LEN + n] = lpcRes[n]

    # 4. Open-loop pitch estimation using relaxed-SIMD lag correlations
    silk_ltp_corr_rsimd(
      addr lpcRes[0],
      addr gState.resMem[HIST_LEN],
      int32(SUBFR_LEN * 2),
      int32(MIN_PITCH_LAG),
      int32(MAX_PITCH_LAG),
      addr corrBuf[0],
      addr energyBuf[0]
    )

    var targetPow = 1e-6'f32
    for n in 0 ..< SUBFR_LEN * 2:
      targetPow += lpcRes[n] * lpcRes[n]

    var bestLag = MIN_PITCH_LAG
    var bestNormCorr = -1.0'f32
    for i in 0 ..< LAG_COUNT:
      let nc = corrBuf[i] / c_sqrtf(targetPow * energyBuf[i])
      if nc > bestNormCorr:
        bestNormCorr = nc
        bestLag = MIN_PITCH_LAG + i

    # 5. Branch-hinted WAT voicing classifier & LSF ordering verifier
    let voicing = silk_classify_voicing_hinted(
      frameEnergy, bestNormCorr, zcr, addr lsfQuant[0], int32(LPC_ORDER)
    )
    if voicing == 1:
      inc gResult.voicedFrames

    # Emit frame header to bitstream (LSF index, voicing, pitch lag)
    gResult.bitstream[bsPos] = uint8((lsfIdx shr 4) and 0xff'u32)
    gResult.bitstream[bsPos + 1] = uint8((lsfIdx and 0x0f'u32) or (uint32(voicing and 1) shl 7))
    gResult.bitstream[bsPos + 2] = uint8(bestLag and 0xff)
    gResult.bitstream[bsPos + 3] = uint8((bestLag shr 8) and 0xff)
    bsPos += 4

    # 6. Subframe 5-tap M-LTP + perceptual noise-shaping excitation quantizer + local decoder
    for sf in 0 ..< NUM_SUBFR:
      let sfOff = sf * SUBFR_LEN
      let lag = bestLag

      # Target subframe residual
      for i in 0 ..< SUBFR_LEN:
        subRes[i] = lpcRes[sfOff + i]

      # Closed-loop 5-tap M-LTP codebook search (only active on voiced frames)
      var bestCb = 0
      var bestErr = 1e30'f32
      if voicing == 1:
        for cb in 0 ..< LTP_CB_N:
          var errSum = 0.0'f32
          for i in 0 ..< SUBFR_LEN:
            var p = 0.0'f32
            for tap in 0 ..< LTP_TAPS:
              let rIdx = HIST_LEN + sfOff + i - lag + (tap - 2)
              if rIdx >= 0 and rIdx < HIST_LEN + FRAME_LEN:
                p += gLtpCodebook[cb][tap] * gState.resMem[rIdx]
            let d = subRes[i] - p
            errSum += d * d
          if errSum < bestErr:
            bestErr = errSum
            bestCb = cb

      # Form 5-tap LTP prediction and noise-shaped residual
      var rms = 1e-6'f32
      for i in 0 ..< SUBFR_LEN:
        var p = 0.0'f32
        if voicing == 1:
          for tap in 0 ..< LTP_TAPS:
            let rIdx = HIST_LEN + sfOff + i - lag + (tap - 2)
            if rIdx >= 0 and rIdx < HIST_LEN + FRAME_LEN:
              p += gLtpCodebook[bestCb][tap] * gState.resMem[rIdx]
        ltpPred[i] = p
        let rawDiff = subRes[i] - p
        # Perceptual noise-shaping feedback H_ns(z)
        let nsFb = silk_lpc_dot16_rsimd(addr gState.nsMem[0], addr aWeight1[0]) -
                   silk_lpc_dot16_rsimd(addr gState.nsMem[0], addr aWeight2[0])
        shapedRes[i] = rawDiff - 0.35'f32 * nsFb
        rms += shapedRes[i] * shapedRes[i]

      rms = c_sqrtf(rms / float32(SUBFR_LEN))
      let step = if rms > 1e-4'f32: rms * 0.42'f32 else: 1e-4'f32
      let invStep = 1.0'f32 / step
      let deadzone = step * 0.35'f32

      # Branch-hinted dead-zone excitation quantizer
      let nz = silk_quant_excite_hinted(
        addr shapedRes[0], addr qPulses[0], int32(SUBFR_LEN), invStep, deadzone
      )
      gResult.nonzeroPulses += int(nz)

      # Pack subframe quantization gain + M-LTP index + pulse summary into bitstream
      let gainByte = uint8(min(255, int(step * 400.0'f32)))
      gResult.bitstream[bsPos] = uint8((bestCb and 0x0f) or (int(nz and 0x0f) shl 4))
      gResult.bitstream[bsPos + 1] = gainByte
      bsPos += 2

      # Local decoder reconstruction: LTP + excitation -> LPC synthesis -> de-emphasis
      for i in 0 ..< SUBFR_LEN:
        let qExc = float32(qPulses[i]) * step
        let qErr = shapedRes[i] - qExc
        for k in countdown(LPC_ORDER - 1, 1):
          gState.nsMem[k] = gState.nsMem[k - 1]
        gState.nsMem[0] = qErr

        let recRes = ltpPred[i] + qExc
        gState.resMem[HIST_LEN + sfOff + i] = recRes

        let lpcSynth = recRes + silk_lpc_dot16_rsimd(addr gState.decMem[0], addr aQuant[0])
        for k in countdown(LPC_ORDER - 1, 1):
          gState.decMem[k] = gState.decMem[k - 1]
        gState.decMem[0] = lpcSynth
        gState.synthMem[HIST_LEN + sfOff + i] = preFrame[sfOff + i]

        # De-emphasis: y[n] = x_pre[n] + 0.85 * y[n-1]
        let recOut = lpcSynth + 0.85'f32 * gState.deemphMem
        gState.deemphMem = recOut
        gReconSpeech[baseIdx + sfOff + i] = recOut

        let orig = gInputSpeech[baseIdx + sfOff + i]
        let err = orig - recOut
        sigPow += orig * orig
        errPow += err * err

    # Shift rolling history buffers by FRAME_LEN
    for i in 0 ..< HIST_LEN:
      gState.synthMem[i] = gState.synthMem[FRAME_LEN + i]
      gState.resMem[i] = gState.resMem[FRAME_LEN + i]

  gResult.bitstreamLen = bsPos
  gResult.snrDb = 10.0'f32 * c_log10f((sigPow + 1e-9'f32) / (errPow + 1e-9'f32))
