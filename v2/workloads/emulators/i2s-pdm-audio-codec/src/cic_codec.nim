## Embedded MEMS PDM Microphone & I2S Codec Controller
## Decimates 3.072 MHz 1-bit PDM streams (OSR = 64) into 48 kHz 24-bit PCM frames
## via a 3-stage SIMD128 Cascaded Integrator-Comb (CIC) filter and serializes TDM I2S slots.

proc cic_decimate4_simd*(
  pdmWords: ptr uint32,
  pcmOut: ptr int32,
  numFrames: cint,
  integrators: ptr int32,
  combDelay: ptr int32
) {.importc.}

proc i2s_pack_tdm_simd*(
  pcm4: ptr int32,
  i2sSlots: ptr uint32,
  numFrames: cint,
  gainQ15: int32
) {.importc.}

const
  Osr* = 64
  NumChannels* = 4
  SampleRateHz* = 48000

type
  CodecReg* = object
    ctrl*: uint32
    osrDiv*: uint32
    gainQ8*: int32
    dcAlphaShift*: int32
    frameCount*: uint64
    clipCount*: uint64

  CicCodec* = object
    regs*: CodecReg
    integrators*: array[12, int32]
    combDelay*: array[12, int32]
    dcPrevX*: array[4, int32]
    dcPrevY*: array[4, int64]

proc initCodec*(gainQ8: int32 = 256): CicCodec =
  result.regs.ctrl = 0x0001_000F'u32 # Enable + 4 PDM channels active
  result.regs.osrDiv = uint32(Osr)
  result.regs.gainQ8 = gainQ8
  result.regs.dcAlphaShift = 9 # ~15 Hz high-pass corner at 48 kHz
  result.regs.frameCount = 0'u64
  result.regs.clipCount = 0'u64

# 2nd-order Sigma-Delta PDM modulator (3.072 MHz) generating bit-packed 4-channel PDM stream.
# Uses fixed-point Q16 integrators for bit-exact V8/Wasmtime determinism.
proc generatePdmTestFrames*(numFrames: int, mode: int): seq[uint32] =
  result = newSeq[uint32](numFrames * 8)
  var sd1: array[4, int32]
  var sd2: array[4, int32]
  var phase: array[4, uint32]
  # Distinct MEMS channel frequencies at 3.072 MHz (phase step = freq * 2^32 / 3072000)
  let baseSteps = [
    1398101'u32,  # ~1.0 kHz
    4194304'u32,  # ~3.0 kHz
    6990507'u32,  # ~5.0 kHz
    9786710'u32   # ~7.0 kHz
  ]
  # Half-cycle triangle / square approximation LUT (16 steps, Q15 amplitude +/-16384)
  let waveLut = [
    0'i32, 6270, 11585, 15137, 16384, 15137, 11585, 6270,
    0, -6270, -11585, -15137, -16384, -15137, -11585, -6270
  ]

  for f in 0 ..< numFrames:
    for half in 0 ..< 2:
      var words: array[4, uint32]
      for b in 0 ..< 32:
        let clk = f * 64 + half * 32 + b
        for ch in 0 ..< 4:
          var target: int32
          if mode == 0:
            # Constant +0.5 FS on ch0, -0.5 FS on ch1, alternating 0 on ch2, +0.25 FS on ch3
            if ch == 0: target = 16384
            elif ch == 1: target = -16384
            elif ch == 2: target = 0
            else: target = 8192
          elif mode == 1:
            let step = baseSteps[ch]
            phase[ch] += step
            let idx = int((phase[ch] shr 28) and 15'u32)
            target = waveLut[idx]
          else:
            # Frequency sweep chirp + channel crosstalk envelope
            let step = baseSteps[ch] + uint32(clk * (ch + 1) * 4)
            phase[ch] += step
            let idx = int((phase[ch] shr 28) and 15'u32)
            let env = if ((clk shr 10) and 1) == 0: waveLut[idx] else: waveLut[idx] div 2
            target = env + int32(((clk * 13 + ch * 37) and 127) - 64)

          # 2nd-order Sigma-Delta loop (quantizer feedback +/-32768)
          let prevOut = if sd2[ch] >= 0: 32768'i32 else: -32768'i32
          let bit = if sd2[ch] >= 0: 1'u32 else: 0'u32
          sd1[ch] += target - prevOut
          sd2[ch] += sd1[ch] - (prevOut * 2)
          # Clamp integrators to prevent loop runaway under transient chirps
          if sd1[ch] > 131072: sd1[ch] = 131072
          elif sd1[ch] < -131072: sd1[ch] = -131072
          if sd2[ch] > 262144: sd2[ch] = 262144
          elif sd2[ch] < -262144: sd2[ch] = -262144

          words[ch] = words[ch] or (bit shl b)
      for ch in 0 ..< 4:
        result[f * 8 + half * 4 + ch] = words[ch]

proc processAudioBlock*(
  codec: var CicCodec,
  pdmWords: seq[uint32],
  applyDcBlock: bool
): tuple[pcm: seq[int32], i2sSlots: seq[uint32]] =
  let numFrames = pdmWords.len div 8
  var pcm = newSeq[int32](numFrames * 4)
  var i2sSlots = newSeq[uint32](numFrames * 4)

  if numFrames > 0:
    cic_decimate4_simd(
      unsafeAddr pdmWords[0],
      addr pcm[0],
      cint(numFrames),
      addr codec.integrators[0],
      addr codec.combDelay[0]
    )

  if applyDcBlock:
    let shift = codec.regs.dcAlphaShift
    for f in 0 ..< numFrames:
      for ch in 0 ..< 4:
        let x = pcm[f * 4 + ch]
        let diff = int64(x - codec.dcPrevX[ch])
        # y[n] = x[n] - x[n-1] + (1 - 2^-shift) * y[n-1]
        let y = diff + codec.dcPrevY[ch] - (codec.dcPrevY[ch] shr shift)
        codec.dcPrevX[ch] = x
        codec.dcPrevY[ch] = y
        var clamped = int32(y)
        if clamped > 8388607:
          clamped = 8388607
          inc codec.regs.clipCount
        elif clamped < -8388608:
          clamped = -8388608
          inc codec.regs.clipCount
        pcm[f * 4 + ch] = clamped

  if numFrames > 0:
    i2s_pack_tdm_simd(
      addr pcm[0],
      addr i2sSlots[0],
      cint(numFrames),
      codec.regs.gainQ8
    )

  codec.regs.frameCount += uint64(numFrames)
  (pcm, i2sSlots)
