import pore_model

{.compile: "dtw_simd.c".}

proc squig_zscore_simd(raw: ptr float32; normOut: ptr float32; n: cint; outMean: ptr float32; outStd: ptr float32) {.importc.}
proc squig_quantize_sat_i16(src: ptr float32; dst: ptr int16; n: cint; scale: float32): cint {.importc.}
proc squig_dtw_band_simd(
  query: ptr float32; qlen: cint;
  refSig: ptr float32; rlen: cint;
  bandRadius: cint;
  pathQ: ptr int16; pathR: ptr int16;
  outPathLen: ptr cint
): float32 {.importc.}

type
  SquiggleTrace* = object
    expectedEvents*: seq[float32]
    rawSamples*: seq[float32]
    segmentedEvents*: seq[float32]
    normEvents*: seq[float32]
    quantizedRaw*: seq[int16]
    meanPa*: float32
    stdPa*: float32

  DtwAlignment* = object
    totalCost*: float32
    meanStepCost*: float32
    pathLen*: int
    pathQ*: seq[int16]
    pathR*: seq[int16]

proc uniformFloat(rng: var uint64): float32 {.inline.} =
  # Deterministic [0, 1) from upper 24 bits
  float32(splitmix64(rng) shr 40) * (1.0'f32 / 16777216.0'f32)

proc cltGauss(rng: var uint64): float32 {.inline.} =
  # Irwin-Hall N=6 approximation of N(0,1) without transcendental deps
  var s = 0.0'f32
  for _ in 0 ..< 6:
    s += uniformFloat(rng)
  (s - 3.0'f32) * 1.4142135'f32

proc simulateSquiggle*(model: PoreModel; dna: openArray[uint8]; rng: var uint64; addNoise: bool): SquiggleTrace =
  let nEvents = max(0, dna.len - KMER_LEN + 1)
  result.expectedEvents = newSeq[float32](nEvents)
  result.rawSamples = newSeqOfCap[float32](nEvents * 10)
  result.segmentedEvents = newSeq[float32](nEvents)

  var drift = 0.0'f32
  for i in 0 ..< nEvents:
    let kidx = encodeKmer(dna, i)
    let km = model[kidx]
    result.expectedEvents[i] = km.levelMean

    var dwell = int(km.dwellMean + 0.5'f32)
    if addNoise:
      let jitter = int(splitmix64(rng) mod 5'u64) - 2
      dwell = max(4, dwell + jitter)
      drift = 0.995'f32 * drift + 0.04'f32 * cltGauss(rng)
    else:
      dwell = 6

    var evSum = 0.0'f32
    for _ in 0 ..< dwell:
      let noise = if addNoise: km.levelStd * cltGauss(rng) + drift else: 0.0'f32
      let samp = km.levelMean + noise
      result.rawSamples.add(samp)
      evSum += samp

    result.segmentedEvents[i] = evSum / float32(dwell)

  # Pad tail slightly for safe 16-byte SIMD reads if needed
  result.normEvents = newSeq[float32](nEvents + 4)
  if nEvents > 0:
    squig_zscore_simd(
      addr result.segmentedEvents[0],
      addr result.normEvents[0],
      cint(nEvents),
      addr result.meanPa,
      addr result.stdPa
    )
    result.normEvents.setLen(nEvents)

  let rawLen = result.rawSamples.len
  result.quantizedRaw = newSeq[int16](rawLen + 8)
  if rawLen > 0:
    discard squig_quantize_sat_i16(
      addr result.rawSamples[0],
      addr result.quantizedRaw[0],
      cint(rawLen),
      16.0'f32
    )
    result.quantizedRaw.setLen(rawLen)

proc normalizeExpected*(expected: openArray[float32]): seq[float32] =
  let n = expected.len
  result = newSeq[float32](n + 4)
  var m, s: float32
  if n > 0:
    squig_zscore_simd(addr expected[0], addr result[0], cint(n), addr m, addr s)
  result.setLen(n)

proc alignDtwBanded*(queryNorm, refNorm: openArray[float32]; bandRadius: int): DtwAlignment =
  let qlen = queryNorm.len
  let rlen = refNorm.len
  let maxPath = qlen + rlen + 4
  result.pathQ = newSeq[int16](maxPath)
  result.pathR = newSeq[int16](maxPath)
  var plen: cint = 0
  let cost = squig_dtw_band_simd(
    addr queryNorm[0], cint(qlen),
    addr refNorm[0], cint(rlen),
    cint(bandRadius),
    addr result.pathQ[0],
    addr result.pathR[0],
    addr plen
  )
  result.totalCost = cost
  result.pathLen = int(plen)
  result.pathQ.setLen(result.pathLen)
  result.pathR.setLen(result.pathLen)
  result.meanStepCost = if result.pathLen > 0: cost / float32(result.pathLen) else: 0.0'f32
