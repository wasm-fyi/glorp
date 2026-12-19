import std/math

proc simd_measure_mag_energy(spins: ptr int8, L: cint, outMag, outEnergy: ptr int32) {.importc.}
proc simd_hash_spins*(spins: ptr int8, nSpins: cint, seed: uint64): uint64 {.importc.}

type
  WolffLattice* = object
    L*: int
    nSpins*: int
    spins*: seq[int8]
    queue*: seq[int32]
    rng*: uint64

  WolffSummary* = object
    meanAbsM*: float64
    meanE*: float64
    meanClusterFrac*: float64
    chi*: float64
    cv*: float64
    binderU4*: float64
    totalFlipped*: uint64

proc mix64*(xIn: uint64): uint64 {.inline.} =
  var x = xIn + 0x9E3779B97F4A7C15'u64
  x = (x xor (x shr 30)) * 0xBF58476D1CE4E5B9'u64
  x = (x xor (x shr 27)) * 0x94D049BB133111EB'u64
  x xor (x shr 31)

proc nextU64(rng: var uint64): uint64 {.inline.} =
  rng = mix64(rng)
  rng

proc initWolffLattice*(L: int, seed: uint64): WolffLattice =
  let n = L * L
  var spins = newSeq[int8](n)
  var rng = seed
  for i in 0 ..< n:
    spins[i] = if (nextU64(rng) and 1'u64) == 0'u64: 1'i8 else: -1'i8
  WolffLattice(
    L: L,
    nSpins: n,
    spins: spins,
    queue: newSeq[int32](n),
    rng: rng
  )

proc wolffClusterStep*(lat: var WolffLattice, pAddThresh: uint64): int =
  ## Grows and flips a single Fortuin-Kasteleyn spin cluster via BFS queue.
  let L = lat.L
  let n = lat.nSpins
  let seedIdx = int(nextU64(lat.rng) mod uint64(n))
  let targetSpin = lat.spins[seedIdx]
  let flippedSpin = -targetSpin

  lat.spins[seedIdx] = flippedSpin
  var head = 0
  var tail = 1
  lat.queue[0] = int32(seedIdx)

  while head < tail:
    let idx = int(lat.queue[head])
    inc head
    let y = idx div L
    let x = idx - y * L

    let xm = if x == 0: L - 1 else: x - 1
    let xp = if x + 1 == L: 0 else: x + 1
    let ym = if y == 0: L - 1 else: y - 1
    let yp = if y + 1 == L: 0 else: y + 1

    let nbs = [
      y * L + xm,
      y * L + xp,
      ym * L + x,
      yp * L + x
    ]
    for k in 0 ..< 4:
      let nb = nbs[k]
      if lat.spins[nb] == targetSpin:
        if (nextU64(lat.rng) shr 11) < pAddThresh:
          lat.spins[nb] = flippedSpin
          lat.queue[tail] = int32(nb)
          inc tail
  tail

proc runWolffSweep*(
  lat: var WolffLattice,
  temp: float64,
  thermSteps: int,
  sampleSteps: int
): WolffSummary =
  let beta = 1.0 / temp
  let pAdd = 1.0 - exp(-2.0 * beta)
  let pThresh = uint64(pAdd * 9007199254740992.0)

  for _ in 0 ..< thermSteps:
    discard wolffClusterStep(lat, pThresh)

  var sumAbsM = 0.0
  var sumM2 = 0.0
  var sumM4 = 0.0
  var sumE = 0.0
  var sumE2 = 0.0
  var sumC = 0.0
  var totalFlipped = 0'u64

  let invN = 1.0 / float64(lat.nSpins)
  for _ in 0 ..< sampleSteps:
    let csize = wolffClusterStep(lat, pThresh)
    totalFlipped += uint64(csize)
    sumC += float64(csize) * invN

    var magI, engI: int32
    simd_measure_mag_energy(addr lat.spins[0], cint(lat.L), addr magI, addr engI)
    let m = float64(magI) * invN
    let m2 = m * m
    let e = float64(engI) * invN
    sumAbsM += abs(m)
    sumM2 += m2
    sumM4 += m2 * m2
    sumE += e
    sumE2 += e * e

  let invS = 1.0 / float64(sampleSteps)
  let meanAbsM = sumAbsM * invS
  let meanM2 = sumM2 * invS
  let meanM4 = sumM4 * invS
  let meanE = sumE * invS
  let meanE2 = sumE2 * invS
  let meanC = sumC * invS

  WolffSummary(
    meanAbsM: meanAbsM,
    meanE: meanE,
    meanClusterFrac: meanC,
    chi: beta * float64(lat.nSpins) * (meanM2 - meanAbsM * meanAbsM),
    cv: beta * beta * float64(lat.nSpins) * (meanE2 - meanE * meanE),
    binderU4: if meanM2 > 1.0e-12: 1.0 - meanM4 / (3.0 * meanM2 * meanM2) else: 0.0,
    totalFlipped: totalFlipped
  )
