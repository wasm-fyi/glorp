import pore_model
import squiggle

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc verifyKat(model: PoreModel): bool =
  var rng = 0x13572468ACE01234'u64
  let dna = synthDna(rng, 140)
  let clean = simulateSquiggle(model, dna, rng, false)
  let refNorm = normalizeExpected(clean.expectedEvents)

  # Identical clean signal -> near-zero DTW cost and exact diagonal path
  let selfAln = alignDtwBanded(clean.normEvents, refNorm, 16)
  if selfAln.totalCost > 1e-3'f32:
    return false
  if selfAln.pathLen != refNorm.len:
    return false

  # Mutated read with SNPs & indels -> positive finite cost, longer path
  var dnaMut = mutateDna(rng, dna, 45, 25)
  let mutTrace = simulateSquiggle(model, dnaMut, rng, true)
  let mutAln = alignDtwBanded(mutTrace.normEvents, refNorm, 28)
  if mutAln.totalCost <= selfAln.totalCost + 1.0'f32:
    return false
  if mutAln.pathLen < max(mutTrace.normEvents.len, refNorm.len):
    return false

  true

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let model = buildPoreModel()
  if not verifyKat(model):
    return 0xDEAD0001'u64

  var rng = 0x9E3779B97F4A7C15'u64
  var acc = 14695981039346656037'u64

  # Simulate 3 reference contigs and 12 noisy/mutated nanopore reads aligned via Sakoe-Chiba DTW
  for contigIdx in 0 ..< 3:
    let refDna = synthDna(rng, 420 + contigIdx * 64)
    let refTrace = simulateSquiggle(model, refDna, rng, false)
    let refNorm = normalizeExpected(refTrace.expectedEvents)

    for readIdx in 0 ..< 4:
      let readDna = mutateDna(rng, refDna, 18 + readIdx * 8, 10 + readIdx * 4)
      let readTrace = simulateSquiggle(model, readDna, rng, true)
      let band = max(24, abs(readTrace.normEvents.len - refNorm.len) + 20)
      let aln = alignDtwBanded(readTrace.normEvents, refNorm, band)

      # Quantize alignment cost and sample raw trace + traceback path into deterministic hash
      let costQ = uint64(int64(aln.totalCost * 1000.0'f32 + 0.5'f32))
      let meanQ = uint64(int64(readTrace.meanPa * 100.0'f32 + 0.5'f32))
      let stdQ = uint64(int64(readTrace.stdPa * 1000.0'f32 + 0.5'f32))
      acc = fnv64(acc, costQ)
      acc = fnv64(acc, (meanQ shl 24) xor stdQ)
      acc = fnv64(acc, uint64(aln.pathLen))

      let step = max(1, readTrace.quantizedRaw.len div 32)
      var idx = 0
      while idx < readTrace.quantizedRaw.len:
        acc = fnv64(acc, uint64(uint16(readTrace.quantizedRaw[idx])))
        idx += step

      let pstep = max(1, aln.pathLen div 24)
      var pidx = 0
      while pidx < aln.pathLen:
        acc = fnv64(acc, (uint64(uint16(aln.pathQ[pidx])) shl 16) or uint64(uint16(aln.pathR[pidx])))
        pidx += pstep

  acc
