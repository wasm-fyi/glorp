{.push checks: off.}

import biquad

const
  SAMPLE_RATE = 48000.0
  BLOCK_LEN   = 4096

var
  gLeftIn:  array[BLOCK_LEN, float64]
  gRightIn: array[BLOCK_LEN, float64]
  gXoverL:  Lr4Crossover3Way
  gXoverR:  Lr4Crossover3Way

proc fnvMix64(h, v: uint64): uint64 {.inline.} =
  var acc = h xor v
  acc *= 0x100000001b3'u64
  acc

proc verifyFlatSumAndCrossover(): bool =
  var xover: Lr4Crossover3Way
  let fLow = 350.0
  let fHigh = 3200.0
  init(xover, fLow, fHigh, SAMPLE_RATE)

  # 1. Impulse energy conservation: sum of (low + mid + high)^2 == 1.0 (all-pass flat magnitude!)
  var sumEnergy = 0.0
  for i in 0 ..< 2048:
    let x = if i == 0: 1.0 else: 0.0
    let (lo, mi, hi) = split(xover, x)
    let tot = lo + mi + hi
    sumEnergy += tot * tot
  if cFabs(sumEnergy - 1.0) > 1e-4:
    return false

  # 2. Verify -6 dB (0.5 amplitude) crossover gain at fLow and fHigh
  resetState(xover)
  var lowSq = 0.0
  var midSq = 0.0
  var inSq = 0.0
  for i in 0 ..< 4096:
    let x = cSin(2.0 * PI * fLow * float64(i) / SAMPLE_RATE)
    let (lo, mi, hi) = split(xover, x)
    discard hi
    if i >= 2048:
      inSq += x * x
      lowSq += lo * lo
      midSq += mi * mi
  let lowGain = cSqrt(lowSq / inSq)
  let midGain = cSqrt(midSq / inSq)
  if cFabs(lowGain - 0.5) > 0.02 or cFabs(midGain - 0.5) > 0.02:
    return false

  return true

proc benchmark(): uint64 {.exportc.} =
  if not verifyFlatSumAndCrossover():
    return 0xDEAD000300000001'u64

  var checksum: uint64 = 0xcbf29ce484222325'u64

  # 3 crossover presets: studio monitors (250/2500), PA 3-way (400/3800), hi-fi (180/2200)
  const presets = [
    (250.0, 2500.0),
    (400.0, 3800.0),
    (180.0, 2200.0),
  ]

  for pIdx in 0 ..< presets.len:
    let (fLow, fHigh) = presets[pIdx]
    init(gXoverL, fLow, fHigh, SAMPLE_RATE)
    init(gXoverR, fLow, fHigh, SAMPLE_RATE)

    # Generate multi-band stereo test signal (sub bass + midrange vocal + treble + chirp)
    # Tapered with 1024-sample zero tail so Parseval energy conservation holds across the all-pass sum.
    for i in 0 ..< BLOCK_LEN:
      if i < 3072:
        let t = float64(i) / SAMPLE_RATE
        let env = if i > 2816: float64(3072 - i) / 256.0 else: 1.0
        let sub = 0.45 * cSin(2.0 * PI * 72.0 * t)
        let mid = 0.35 * cSin(2.0 * PI * 880.0 * t + 0.3 * float64(pIdx))
        let top = 0.25 * cSin(2.0 * PI * 6400.0 * t)
        let sweep = 0.20 * cSin(2.0 * PI * (120.0 + 4000.0 * t) * t)
        gLeftIn[i] = env * (sub + mid + top + sweep)
        gRightIn[i] = env * (sub - 0.8 * mid + 0.9 * top + 0.7 * sweep)
      else:
        gLeftIn[i] = 0.0
        gRightIn[i] = 0.0

    var inEnergyL = 0.0
    var sumEnergyL = 0.0
    var bandEnergyL = [0.0, 0.0, 0.0]

    for i in 0 ..< BLOCK_LEN:
      let xl = gLeftIn[i]
      let xr = gRightIn[i]
      let (ll, ml, hl) = split(gXoverL, xl)
      let (lr, mr, hr) = split(gXoverR, xr)

      let sumL = ll + ml + hl
      let sumR = lr + mr + hr

      inEnergyL += xl * xl
      sumEnergyL += sumL * sumL
      bandEnergyL[0] += ll * ll
      bandEnergyL[1] += ml * ml
      bandEnergyL[2] += hl * hl

      let qL = int64(sumL * 16777216.0)
      let qR = int64(sumR * 16777216.0)
      let qBand = int64((ll - ml + hl) * 16777216.0)
      checksum = fnvMix64(checksum, cast[uint64](qL))
      checksum = fnvMix64(checksum, cast[uint64](qR))
      checksum = fnvMix64(checksum, cast[uint64](qBand))

    # Flat magnitude verification (Parseval energy conservation)
    if cFabs(sumEnergyL / inEnergyL - 1.0) > 1e-3:
      return 0xDEAD000300000002'u64

    checksum = fnvMix64(checksum, uint64(int64(bandEnergyL[0] * 1000.0)))
    checksum = fnvMix64(checksum, uint64(int64(bandEnergyL[1] * 1000.0)))
    checksum = fnvMix64(checksum, uint64(int64(bandEnergyL[2] * 1000.0)))

  return checksum
