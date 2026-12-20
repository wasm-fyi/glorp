{.push checks: off.}

import hopfield_math
import hopfield_net
import patterns

var gNet: ModernHopfield
var gQueries: array[16 * MaxD, float64]
var gValues: array[MaxM * MaxD, float64]
var gAttnOut: array[16 * MaxD, float64]

proc verifyHopfieldInvariants(): bool =
  populatePrototypeBank(gNet, 24, 32, 0x40CF_0001_0001'u64)
  var xi: array[MaxD, float64]
  for j in 0 ..< 32:
    xi[j] = gNet.patterns[5 * 32 + j]

  # 1. Exact stored pattern must be a fixed point at high inverse temperature beta=8.0
  let resFixed = retrieve(gNet, xi, beta = 8.0, maxSteps = 5, tol = 1e-9)
  if not resFixed.monotoneOk or resFixed.bestPattern != 5 or resFixed.cosineSim < 0.999999:
    return false

  # 2. Energy must descend monotonically during multi-step retrieval from noisy probe
  var rng = 0x40CF_0001_0002'u64
  makeNoisyProbe(gNet, 11, xi, noiseSigma = 0.45, maskFraction = 0.35, rng = rng)
  let resNoisy = retrieve(gNet, xi, beta = 2.5, maxSteps = 12, tol = 1e-9)
  if not resNoisy.monotoneOk or resNoisy.finalEnergy > resNoisy.initEnergy + 1e-9:
    return false
  if resNoisy.bestPattern != 11 or resNoisy.cosineSim < 0.99:
    return false

  return true

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()

  if not verifyHopfieldInvariants():
    return 0xDEAD0001'u64

  var digest = 0xcbf29ce484222325'u64
  var xi: array[MaxD, float64]

  # Bank 1: M=32 patterns in D=64, sweep inverse temperatures beta across phase transition
  populatePrototypeBank(gNet, 32, 64, 0x40CF_1001_2026'u64)
  let betas = [0.15, 0.75, 2.5, 8.0]
  var prevMeanEntropy = 1e9

  for bIdx in 0 ..< betas.len:
    let beta = betas[bIdx]
    var hits = 0
    var entropySum = 0.0
    var rng = 0x40CF_2000'u64 + uint64(bIdx) * 997'u64

    for probe in 0 ..< 32:
      let target = probe
      makeNoisyProbe(gNet, target, xi, noiseSigma = 0.50, maskFraction = 0.40, rng = rng)
      let res = retrieve(gNet, xi, beta = beta, maxSteps = 10, tol = 1e-7)
      if not res.monotoneOk:
        return 0xDEAD0002'u64
      if res.bestPattern == target and res.cosineSim > 0.95:
        hits += 1
      entropySum += res.entropy
      digest = fnvMixF64(digest, res.finalEnergy, 1e4)
      digest = fnvMixF64(digest, res.cosineSim, 1e5)
      digest = fnvMixU64(digest, uint64(res.bestPattern))

    let meanEnt = entropySum / 32.0
    # Higher beta must sharpen softmax attention -> strictly lower entropy
    if bIdx > 0 and meanEnt >= prevMeanEntropy + 1e-6:
      return 0xDEAD0003'u64
    prevMeanEntropy = meanEnt

    if bIdx == 3 and hits < 29:
      return 0xDEAD0004'u64
    digest = fnvMixU64(digest, uint64(hits))
    digest = fnvMixF64(digest, meanEnt, 1e5)

  # Bank 2: M=48 patterns in D=48, Hopfield associative attention layer evaluation
  populatePrototypeBank(gNet, 48, 48, 0x40CF_3001_2026'u64)
  var rng2 = 0x40CF_4001_2026'u64
  for i in 0 ..< 48 * 48:
    gValues[i] = gNet.patterns[i] * 0.5 + 0.1 * nextNormal(rng2)
  for q in 0 ..< 16:
    let pat = (q * 3) mod 48
    for j in 0 ..< 48:
      gQueries[q * 48 + j] = gNet.patterns[pat * 48 + j] + 0.35 * nextNormal(rng2)

  hopfieldAttentionLayer(gQueries, gNet.patterns, gValues, gAttnOut, 16, 48, 48, beta = 4.0)
  for i in countup(0, 16 * 48 - 1, 3):
    digest = fnvMixF64(digest, gAttnOut[i], 1e5)

  return digest
