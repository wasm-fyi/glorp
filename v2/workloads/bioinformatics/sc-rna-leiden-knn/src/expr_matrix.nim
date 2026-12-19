import std/math

proc simd_l2_normalize*(v: ptr float32, dim: int32) {.importc.}

const
  NUM_CELLS* = 216
  NUM_GENES* = 64
  NUM_TYPES* = 6

type
  ScRnaCohort* = object
    numCells*: int
    numGenes*: int
    expr*: seq[float32] # Row-major NUM_CELLS x NUM_GENES (log1p-CPM & L2 unit normalized)
    trueType*: seq[int32]

proc xorshift64(s: var uint64): uint64 {.inline.} =
  s = s xor (s shl 13)
  s = s xor (s shr 7)
  s = s xor (s shl 17)
  s

# Generates synthetic scRNA-seq count matrix across 6 cell populations (e.g. T/B/Mono/NK/DC/Ery)
# with negative-binomial-like UMI bursts, gene-module markers, dropout sparsity, and log1p-CPM + L2 norm.
proc generateScRnaCohort*(seed: uint64): ScRnaCohort =
  result.numCells = NUM_CELLS
  result.numGenes = NUM_GENES
  result.expr = newSeq[float32](NUM_CELLS * NUM_GENES)
  result.trueType = newSeq[int32](NUM_CELLS)

  var rng = seed

  # Define 6 cell-type gene expression centroids (10 marker genes strongly enriched per type)
  var profile: array[NUM_TYPES * NUM_GENES, float64]
  for t in 0 ..< NUM_TYPES:
    for g in 0 ..< NUM_GENES:
      let baseRate = 0.4 + 0.3 * float64((g * 3 + t) mod 5) / 5.0
      let isMarker = (g >= t * 10) and (g < t * 10 + 10)
      let isShared = (t < 2 and g >= 60 and g < 62) or (t >= 2 and t < 4 and g >= 62)
      profile[t * NUM_GENES + g] =
        if isMarker: 14.0 + 3.0 * float64((g + t) mod 3)
        elif isShared: 5.5
        else: baseRate

  var rawCounts: array[NUM_GENES, float64]
  for c in 0 ..< NUM_CELLS:
    # Uneven realistic cluster sizes across 6 cell types
    let ctype =
      if c < 48: 0
      elif c < 90: 1
      elif c < 130: 2
      elif c < 166: 3
      elif c < 194: 4
      else: 5
    result.trueType[c] = int32(ctype)

    # Library size factor (sequencing depth heterogeneity: 0.6x .. 1.6x)
    let depth = 0.6 + float64(xorshift64(rng) and 0x3FF'u64) / 1024.0
    var sumUmi = 0.0

    for g in 0 ..< NUM_GENES:
      let r = xorshift64(rng)
      let mu = profile[ctype * NUM_GENES + g] * depth
      # Zero-inflated dropout for low-expression genes
      let dropProb = if mu < 1.5: 45'u64 else: 8'u64
      if (r mod 100'u64) < dropProb:
        rawCounts[g] = 0.0
      else:
        let noise = 0.55 + 0.90 * float64((r shr 10) and 0xFF'u64) / 256.0
        let umi = float64(int(mu * noise + 0.5))
        rawCounts[g] = umi
        sumUmi += umi

    if sumUmi < 1.0:
      sumUmi = 1.0
    let scale = 10000.0 / sumUmi
    let rowOff = c * NUM_GENES
    for g in 0 ..< NUM_GENES:
      result.expr[rowOff + g] = float32(ln(1.0 + rawCounts[g] * scale))

    # L2-normalize each cell vector with SIMD128 so cosine similarity reduces to dot product
    simd_l2_normalize(addr result.expr[rowOff], int32(NUM_GENES))
