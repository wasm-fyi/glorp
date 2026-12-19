{.push checks: off.}

import types

type
  MsaAlignment* = object
    nTaxa*: int32
    seqLen*: int32
    seqs*: array[MAX_TAXA, array[MSA_LEN, uint8]]

proc isTransition(a, b: uint8): bool {.inline.} =
  # A=0, C=1, G=2, T=3; transitions are 0<->2 (A<->G) and 1<->3 (C<->T)
  (a xor b) == 2'u8

proc mutateBranch(
  src: ptr array[MSA_LEN, uint8],
  dst: ptr array[MSA_LEN, uint8],
  seqLen: int32,
  branchLen: float64,
  kappa: float64,
  rng: var uint64
) =
  # Expected substitutions per site = branchLen; split into ts/tv using kappa
  let pMut = if branchLen > 0.45: 0.45 else: branchLen
  let tsFrac = kappa / (kappa + 2.0)
  for s in 0 ..< seqLen:
    let base = src[][s]
    if randUnit(rng) < pMut:
      if randUnit(rng) < tsFrac:
        dst[][s] = base xor 2'u8 # transition
      else:
        let flip = uint8(splitmix64(rng) and 1'u64)
        dst[][s] = base xor (1'u8 + flip * 2'u8) # one of the two transversions
    else:
      dst[][s] = base

# Generates an alignment evolved along a bifurcating tree of nTaxa leaves
proc simulateTreeAlignment*(
  msa: var MsaAlignment,
  nTaxa: int32,
  seqLen: int32,
  baseRate: float64,
  kappa: float64,
  rng: var uint64
) =
  msa.nTaxa = nTaxa
  msa.seqLen = seqLen

  # Root ancestral sequence at buffer slot 0, then iteratively split active lineages
  var workSeqs: array[MAX_TAXA, array[MSA_LEN, uint8]]
  for s in 0 ..< seqLen:
    workSeqs[0][s] = uint8(splitmix64(rng) and 3'u64)

  var count: int32 = 1
  while count < nTaxa:
    let parentIdx = int32(splitmix64(rng) mod uint64(count))
    let lenA = baseRate * (0.4 + 1.2 * randUnit(rng))
    let lenB = baseRate * (0.4 + 1.2 * randUnit(rng))
    # Copy parent into new child slot `count`, mutate both branches
    mutateBranch(addr workSeqs[parentIdx], addr workSeqs[count], seqLen, lenA, kappa, rng)
    var tmp: array[MSA_LEN, uint8]
    for s in 0 ..< seqLen:
      tmp[s] = workSeqs[parentIdx][s]
    mutateBranch(addr tmp, addr workSeqs[parentIdx], seqLen, lenB, kappa, rng)
    count += 1

  for i in 0 ..< nTaxa:
    for s in 0 ..< seqLen:
      msa.seqs[i][s] = workSeqs[i][s]

proc computeDistanceMatrix*(
  msa: MsaAlignment,
  model: DistModel,
  mat: var DistMatrix
) =
  let n = msa.nTaxa
  let L = float64(msa.seqLen)
  mat.n = n

  for i in 0 ..< n:
    mat.data[idx(n, i, i)] = 0.0
    for j in (i + 1) ..< n:
      var ts = 0
      var tv = 0
      for s in 0 ..< msa.seqLen:
        let a = msa.seqs[i][s]
        let b = msa.seqs[j][s]
        if a != b:
          if isTransition(a, b):
            ts += 1
          else:
            tv += 1

      var d = 0.0
      if model == dmJukesCantor:
        var p = float64(ts + tv) / L
        if p > 0.72: p = 0.72
        d = -0.75 * c_log(1.0 - (4.0 / 3.0) * p)
      else:
        # Kimura 2-parameter model
        var p = float64(ts) / L
        var q = float64(tv) / L
        var aTerm = 1.0 - 2.0 * p - q
        var bTerm = 1.0 - 2.0 * q
        if aTerm < 0.02: aTerm = 0.02
        if bTerm < 0.02: bTerm = 0.02
        d = -0.5 * c_log(aTerm * c_sqrt(bTerm))

      if d < 0.0: d = 0.0
      mat.data[idx(n, i, j)] = d
      mat.data[idx(n, j, i)] = d

{.pop.}
