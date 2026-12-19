import math_det
import true_peak

const
  BlockLen = 4096
  SampleRate = 48000.0'f64

var
  gMeter: TruePeakMeter
  gChannels: array[4, array[BlockLen, float32]]

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for s in [0, 8, 16, 24, 32, 40, 48, 56]:
    h = h xor ((v shr s) and 0xFF'u64)
    h *= 1099511628211'u64
  return h

proc synthMasteringProgram() =
  for i in 0..<BlockLen:
    let t = float64(i) / SampleRate
    # Ch 0: Classic fs/4 (12 kHz) 45-degree inter-sample peak test!
    # Sample peaks stay at ~0.990 (< 0 dBFS), true analog peak reaches ~1.400 (+2.92 dBTP)!
    gChannels[0][i] = float32(1.40 * sinD(TwoPiD * 12000.0 * t + PiD * 0.25))

    # Ch 1: High-level mastered percussion + sub-bass + 11.25 kHz transient (peaks near -0.5 dBTP)
    let env1 = 0.55 + 0.35 * sinD(TwoPiD * 3.5 * t)
    gChannels[1][i] = float32(env1 * (0.62 * sinD(TwoPiD * 65.0 * t) + 0.42 * sinD(TwoPiD * 11250.0 * t + 0.4)))

    # Ch 2: Brickwall-limited program (-1.0 dBFS samples, inter-sample overs > 0 dBTP)
    var raw2 = 1.18 * sinD(TwoPiD * 9600.0 * t + 0.35) + 0.35 * sinD(TwoPiD * 180.0 * t)
    if raw2 > 0.891: raw2 = 0.891
    elif raw2 < -0.891: raw2 = -0.891
    gChannels[2][i] = float32(raw2)

    # Ch 3: Clean -6 dBTP reference tone (must have 0 clips!)
    gChannels[3][i] = float32(0.50 * sinD(TwoPiD * 1000.0 * t))

proc benchmark*(): uint64 {.exportc.} =
  initMeter(gMeter)
  synthMasteringProgram()

  var h: uint64 = 14695981039346656037'u64
  const ClipThresh = 1.0'f32 # 0.0 dBTP

  for ch in 0..<4:
    processChannel(gMeter, ch, addr gChannels[ch][0], int32(BlockLen), ClipThresh, h)

  # Sanity checks matching ITU-R BS.1770 true-peak behavior:
  # Ch 0: sample peak < 1.00, true peak > 1.35, clipCount > 0
  if gMeter.samplePeakLin[0] >= 1.0'f32: return 0xDEAD0001'u64
  if gMeter.truePeakLin[0] <= 1.35'f32: return 0xDEAD0002'u64
  if gMeter.clipCount[0] == 0'u32: return 0xDEAD0003'u64

  # Ch 2: sample peak <= 0.892, true peak > 0.92 (inter-sample overshoot past brickwall ceiling)
  if gMeter.samplePeakLin[2] > 0.892'f32: return 0xDEAD0004'u64
  if gMeter.truePeakLin[2] <= 0.92'f32: return 0xDEAD0005'u64

  # Ch 3: clean -6 dBTP signal must have zero clips and true peak ~0.50
  if gMeter.clipCount[3] != 0'u32: return 0xDEAD0006'u64
  if gMeter.truePeakLin[3] < 0.48'f32 or gMeter.truePeakLin[3] > 0.53'f32: return 0xDEAD0007'u64

  for ch in 0..<4:
    let dbTp = dbFromLinear(float64(gMeter.truePeakLin[ch]))
    let qTp = cast[uint64](int64(gMeter.truePeakLin[ch] * 65536.0'f32))
    let qSp = cast[uint64](int64(gMeter.samplePeakLin[ch] * 65536.0'f32))
    let qDb = cast[uint64](int64(dbTp * 1024.0))
    h = fnv1aU64(h, qTp xor (qSp shl 20) xor (qDb shl 40))
    h = fnv1aU64(h, uint64(gMeter.clipCount[ch]))

  return h
