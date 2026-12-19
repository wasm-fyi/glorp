## Rate-Distortion Optimized Viterbi Trellis Quantizer (RDOQ)
## Models HEVC/VVC-style 64-node scan-order DP with CABAC bin rate estimation,
## lambda cost table, optimal Last-Significant-Coefficient search, and CBF=0 skip.

import dct8x8

# Imported from src/rdoq_exn_ref.wat
proc rdoq_throw_all_zero(energy: int32; lam: int32) {.importc, cdecl, noreturn.}
proc rdoq_throw_qp_clamp(qp: int32) {.importc, cdecl, noreturn.}
proc rdoq_eval_mode_ref*(mode: int32; coeffPtr: pointer; qoutPtr: pointer; qp: int32; lambdaQ: int32): int32 {.importc, cdecl.}
proc rdoq_run_trellis_guarded*(coeffPtr: pointer; qoutPtr: pointer; qp: int32; mode: int32): int32 {.importc, cdecl.}

# Imported from src/rdoq_rsimd.c
proc rdoq_sse8x8_rsimd*(orig: pointer; recon: pointer): int32 {.importc, cdecl.}
proc rdoq_activity8x8_rsimd*(blk: pointer): int32 {.importc, cdecl.}

const
  # HEVC/AVC quantizer scale factors for qp%6 = 0..5
  QuantScale: array[6, int32] = [26214'i32, 23302, 20560, 18396, 16384, 14564]
  InvQuantScale: array[6, int32] = [40'i32, 45, 51, 57, 64, 72]

  # Precomputed Lagrangian lambda table (Q4 fixed-point) for QP 0..51
  # lambda(QP) ~= 0.57 * 2^((QP - 12)/3), scaled by 16 for exact integer DP
  LambdaTableQ4: array[52, int32] = [
       1'i32,    1,    1,    2,    2,    3,    4,    5,    6,    8,
      10,   12,   16,   20,   25,   32,   40,   51,   64,   81,
     102,  128,  161,  203,  256,  323,  406,  512,  645,  813,
    1024, 1290, 1625, 2048, 2580, 3251, 4096, 5161, 6502, 8192,
   10321,13004,16384,20643,26008,32768,41285,52016,65536,82570,
  104032,131072
  ]

  # Flat vs perceptual frequency weighting (Q6, 64 = 1.0)
  PerceptWeight8x8: array[64, int32] = [
    64'i32, 64, 64, 66, 68, 70, 74, 78,
    64, 64, 66, 68, 70, 74, 78, 84,
    64, 66, 68, 70, 74, 78, 84, 90,
    66, 68, 70, 74, 78, 84, 90, 96,
    68, 70, 74, 78, 84, 90, 96,104,
    70, 74, 78, 84, 90, 96,104,112,
    74, 78, 84, 90, 96,104,112,120,
    78, 84, 90, 96,104,112,120,128
  ]

type
  TrellisStats* = object
    rdCostTrellis*: int64
    rdCostDeadzone*: int64
    totalBitsQ8*: int32
    lastScanPos*: int32
    nonZeroCount*: int32

proc quantStepShift*(qp: int32): tuple[mf: int32, inv: int32, qbits: int32, iqs: int32] {.inline.} =
  let rem = qp mod 6
  let per = qp div 6
  result.mf = QuantScale[rem]
  result.inv = InvQuantScale[rem]
  result.qbits = 14'i32 + per
  result.iqs = per

proc estimateCoeffBitsQ8(absLevel: int32; scanPos: int32; cgCountGt1: int32;
                         riceParam: int32; mode: int32): int32 {.inline.} =
  ## Estimates CABAC fractional bit rate (in 1/256 bits) for a quantized level.
  if absLevel == 0:
    # Only sig_coeff_flag=0 cost (lower for high-frequency bins)
    let baseSig = if scanPos < 16: 180'i32 elif scanPos < 36: 110'i32 else: 64'i32
    return baseSig

  # sig_coeff_flag = 1 + sign bit (256)
  var bits = 256'i32 + (if scanPos < 16: 310'i32 elif scanPos < 36: 410'i32 else: 520'i32)
  if mode == 2:
    # Chroma contexts have steeper high-freq significance penalty
    bits += 48'i32

  if absLevel == 1:
    # greater1_flag = 0
    if cgCountGt1 < 8:
      bits += 160'i32
    return bits

  # greater1_flag = 1
  if cgCountGt1 < 8:
    bits += 340'i32

  if absLevel == 2:
    # greater2_flag = 0
    bits += 210'i32
    return bits

  # greater2_flag = 1 + Exp-Golomb / Golomb-Rice remainder
  bits += 320'i32
  let rem = absLevel - 3
  let prefix = rem shr riceParam
  let unaryBits = (if prefix < 12: prefix + 1 else: 12) * 256'i32
  let suffixBits = (riceParam + (if prefix >= 4: 4 else: 0)) * 256'i32
  bits + unaryBits + suffixBits

proc lastSigXyBitsQ8(x: int32; y: int32): int32 {.inline.} =
  ## CABAC truncated-unary + fixed-suffix bit cost for LastSigCoeff (x, y) in 8x8.
  let cx = if x < 4: x else: 4 + ((x - 4) shr 1)
  let cy = if y < 4: y else: 4 + ((y - 4) shr 1)
  (cx + cy + 2) * 240'i32

proc deadzoneQuant8x8*(coeffs: ptr UncheckedArray[int32];
                       qout: ptr UncheckedArray[int32];
                       reconCoeff: ptr UncheckedArray[int32];
                       qp: int32; mode: int32): tuple[rdCost: int64, bitsQ8: int32, nnz: int32] =
  let (mf, inv, qbits, iqs) = quantStepShift(qp)
  let dz = if mode == 0: (1'i32 shl (qbits - 2)) else: (1'i32 shl (qbits - 3))
  let lambdaQ4 = LambdaTableQ4[qp]
  var distSum = 0'i64
  var bitsSum = 0'i32
  var lastPos = -1'i32
  var nnz = 0'i32

  for k in 0 ..< 64:
    let idx = DiagScan8x8[k]
    let c = coeffs[idx]
    let absC = if c < 0: -c else: c
    var q = (absC * mf + dz) shr qbits
    if q > 32767: q = 32767
    let sq = if c < 0: -q else: q
    qout[idx] = sq
    let rc = (sq * inv) shl iqs
    reconCoeff[idx] = rc
    let err = int64(c - rc)
    distSum += err * err
    if q > 0:
      nnz += 1
      lastPos = k
      bitsSum += estimateCoeffBitsQ8(q, k, nnz and 7, if q > 6: 2 else: 1, mode)
    else:
      bitsSum += estimateCoeffBitsQ8(0, k, 0, 0, mode)

  if lastPos >= 0:
    let pos = DiagScan8x8[lastPos]
    bitsSum += lastSigXyBitsQ8(pos and 7, pos shr 3)
  else:
    bitsSum = 192'i32

  let rateCost = (int64(lambdaQ4) * int64(bitsSum)) shr 12
  result.rdCost = distSum + rateCost
  result.bitsQ8 = bitsSum
  result.nnz = nnz

proc dequantCoeff(sq: int32; inv: int32; iqs: int32): int32 {.inline.} =
  (sq * inv) shl iqs

proc runViterbiTrellisCore*(coeffs: ptr UncheckedArray[int32];
                            qout: ptr UncheckedArray[int32];
                            qp: int32; mode: int32;
                            stats: ptr TrellisStats): int32 =
  ## Full 64-node Viterbi state trellis over scan order:
  ## States per node s in 0..3 represent candidate offsets from floor quantized level,
  ## carrying context (cgGt1Count, riceParam) along trellis transitions!
  let (mf, inv, qbits, iqs) = quantStepShift(qp)
  let lambdaQ4 = LambdaTableQ4[qp]

  # Pre-check zero energy -> throw Wasm 3.0 exception for fast CBF=0 abort
  var maxAbs = 0'i32
  var energyApprox = 0'i32
  for i in 0 ..< 64:
    let a = if coeffs[i] < 0: -coeffs[i] else: coeffs[i]
    if a > maxAbs: maxAbs = a
    energyApprox += a
  let maxPossibleQ = (maxAbs * mf + (1'i32 shl (qbits - 1))) shr qbits
  if maxPossibleQ == 0 and energyApprox < 24:
    rdoq_throw_all_zero(energyApprox, lambdaQ4)

  # Trellis DP tables: 64 nodes x 4 states
  # State 0: zero level
  # State 1: max(1, base - 1)
  # State 2: base (floor)
  # State 3: base + 1 (ceil)
  var candLevel: array[64, array[4, int32]]
  var nodeZeroDist: array[64, int64]
  var nodeBestCost: array[64, array[4, int64]]
  var nodePrevState: array[64, array[4, int8]]
  var nodeRice: array[64, array[4, int8]]
  var nodeGt1: array[64, array[4, int8]]
  var scanTable: array[64, int32]
  if mode == 0:
    for i in 0 ..< 64: scanTable[i] = HorizScan8x8[i]
  else:
    for i in 0 ..< 64: scanTable[i] = DiagScan8x8[i]

  for k in 0 ..< 64:
    let idx = scanTable[k]
    let c = coeffs[idx]
    let absC = if c < 0: -c else: c
    let sgn = if c < 0: -1'i32 else: 1'i32
    let baseQ = (absC * mf) shr qbits
    let w = PerceptWeight8x8[idx]

    candLevel[k][0] = 0
    candLevel[k][1] = if baseQ > 1: sgn * (baseQ - 1) else: sgn * 1
    candLevel[k][2] = if baseQ > 0: sgn * baseQ else: sgn * 1
    candLevel[k][3] = sgn * (baseQ + 1)

    let err0 = int64(c)
    nodeZeroDist[k] = (err0 * err0 * int64(w)) shr 6

    for s in 0 ..< 4:
      nodeBestCost[k][s] = 0x3FFF_FFFF_FFFF_FFFF'i64
      nodePrevState[k][s] = 0
      nodeRice[k][s] = 0
      nodeGt1[k][s] = 0

  # Initialize node 0
  for s in 0 ..< 4:
    let ql = candLevel[0][s]
    let absQ = if ql < 0: -ql else: ql
    let idx0 = scanTable[0]
    let rc = dequantCoeff(ql, inv, iqs)
    let err = int64(coeffs[idx0] - rc)
    let dist = (err * err * int64(PerceptWeight8x8[idx0])) shr 6
    let bits = estimateCoeffBitsQ8(absQ, 0, 0, 0, mode)
    nodeBestCost[0][s] = dist + ((int64(lambdaQ4) * int64(bits)) shr 12)
    nodeGt1[0][s] = if absQ > 1: 1'i8 else: 0'i8
    nodeRice[0][s] = if absQ > 6: 1'i8 else: 0'i8

  # Forward Viterbi sweep over k = 1..63
  for k in 1 ..< 64:
    let idx = scanTable[k]
    let c = coeffs[idx]
    let w = PerceptWeight8x8[idx]
    let resetCg = (k and 15) == 0

    for s in 0 ..< 4:
      let ql = candLevel[k][s]
      let absQ = if ql < 0: -ql else: ql
      let rc = dequantCoeff(ql, inv, iqs)
      let err = int64(c - rc)
      let dist = (err * err * int64(w)) shr 6

      for ps in 0 ..< 4:
        let prevGt1 = if resetCg: 0'i32 else: int32(nodeGt1[k - 1][ps])
        let prevRice = if resetCg: 0'i32 else: int32(nodeRice[k - 1][ps])
        let bits = estimateCoeffBitsQ8(absQ, k, prevGt1, prevRice, mode)
        let transPenalty = if s != 0 and ps == 0 and k > 24: 18'i64 else: 0'i64
        let stepCost = nodeBestCost[k - 1][ps] + dist + ((int64(lambdaQ4) * int64(bits)) shr 12) + transPenalty
        if stepCost < nodeBestCost[k][s]:
          nodeBestCost[k][s] = stepCost
          nodePrevState[k][s] = int8(ps)
          nodeGt1[k][s] = int8(if absQ > 1 and prevGt1 < 15: prevGt1 + 1 else: prevGt1)
          var nextRice = prevRice
          if absQ > (3 shl prevRice) and nextRice < 4:
            nextRice += 1
          nodeRice[k][s] = int8(nextRice)

  # Precompute suffix zero distortion sum[k+1 .. 63]
  var suffixZeroDist: array[65, int64]
  suffixZeroDist[64] = 0
  for k in countdown(63, 0):
    suffixZeroDist[k] = suffixZeroDist[k + 1] + nodeZeroDist[k]

  # Optimal Last-Significant-Coefficient search + CBF=0 comparison
  let cbf0Cost = suffixZeroDist[0] + ((int64(lambdaQ4) * 192'i64) shr 12)
  var bestTotalCost = cbf0Cost
  var bestLastK = -1'i32
  var bestLastState = 0'i32

  for k in 0 ..< 64:
    let pos = scanTable[k]
    let lastBits = lastSigXyBitsQ8(pos and 7, pos shr 3)
    let lastRate = (int64(lambdaQ4) * int64(lastBits)) shr 12
    for s in 1 ..< 4:
      let total = nodeBestCost[k][s] + suffixZeroDist[k + 1] + lastRate
      if total < bestTotalCost:
        bestTotalCost = total
        bestLastK = int32(k)
        bestLastState = int32(s)

  for i in 0 ..< 64:
    qout[i] = 0

  if bestLastK < 0:
    stats.rdCostTrellis = cbf0Cost
    stats.lastScanPos = -1
    stats.nonZeroCount = 0
    stats.totalBitsQ8 = 192
    return 0

  # Backtrack optimal state sequence from bestLastK down to 0
  var curS = bestLastState
  var nnz = 0'i32
  for k in countdown(bestLastK, 0):
    let idx = scanTable[k]
    let ql = candLevel[k][curS]
    qout[idx] = ql
    if ql != 0:
      nnz += 1
    if k > 0:
      curS = int32(nodePrevState[k][curS])

  stats.rdCostTrellis = bestTotalCost
  stats.lastScanPos = bestLastK
  stats.nonZeroCount = nnz
  stats.totalBitsQ8 = 256 + nnz * 320
  nnz

# Exported C-ABI kernels called by Wasm 3.0 typed-function-references & exceptions in .wat
proc rdoq_kernel_intra_c*(coeffPtr: pointer; qoutPtr: pointer; qp: int32; lambdaQ: int32): int32 {.exportc, cdecl.} =
  var stats: TrellisStats
  discard lambdaQ
  runViterbiTrellisCore(cast[ptr UncheckedArray[int32]](coeffPtr),
                        cast[ptr UncheckedArray[int32]](qoutPtr),
                        qp, 0, addr stats)

proc rdoq_kernel_inter_c*(coeffPtr: pointer; qoutPtr: pointer; qp: int32; lambdaQ: int32): int32 {.exportc, cdecl.} =
  var stats: TrellisStats
  discard lambdaQ
  runViterbiTrellisCore(cast[ptr UncheckedArray[int32]](coeffPtr),
                        cast[ptr UncheckedArray[int32]](qoutPtr),
                        qp, 1, addr stats)

proc rdoq_kernel_chroma_c*(coeffPtr: pointer; qoutPtr: pointer; qp: int32; lambdaQ: int32): int32 {.exportc, cdecl.} =
  var stats: TrellisStats
  discard lambdaQ
  runViterbiTrellisCore(cast[ptr UncheckedArray[int32]](coeffPtr),
                        cast[ptr UncheckedArray[int32]](qoutPtr),
                        qp, 2, addr stats)

proc rdoq_checked_trellis_c*(coeffPtr: pointer; qoutPtr: pointer; qp: int32; mode: int32): int32 {.exportc, cdecl.} =
  if qp < 12 or qp > 46:
    rdoq_throw_qp_clamp(qp)
  let lam = LambdaTableQ4[qp]
  rdoq_eval_mode_ref(mode, coeffPtr, qoutPtr, qp, lam)
