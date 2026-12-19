import ar_types

# Exact Vaseghi/Godsill-Rayner least-squares bidirectional AR gap interpolator.
# Given AR model a[0..P] (a[0] = 1) and an unknown gap x[s .. s+L-1] flanked by
# known boundary samples [s-P .. s-1] and [s+L .. s+L+P-1], the prediction error
# vector over the gap + P trailing equations is:
#   e = A_u * x_u + e_known
# where A_u is (L + P) x L lower-banded Toeplitz with column j having a[0..P]
# starting at row j.
# Minimizing ||e||_2^2 gives normal equations:
#   (A_u^T * A_u + eps * I) * x_u = -A_u^T * e_known
# Solved in O(L^3) via Cholesky factorization L_c * L_c^T = H.

var
  gHessian: array[MAX_GAP * MAX_GAP, float32]
  gChol: array[MAX_GAP * MAX_GAP, float32]
  gRhs: array[MAX_GAP, float32]
  gSolY: array[MAX_GAP, float32]
  gSolX: array[MAX_GAP, float32]
  gKnownErr: array[MAX_GAP + AR_ORDER, float32]

proc sqrtf(x: float32): float32 {.importc, header: "<math.h>".}

proc solveGapCholesky*(frame: var openArray[float32],
                       startIdx, endIdx: int32,
                       a: openArray[float32], order: int32): int32 =
  let gapLen = endIdx - startIdx
  if gapLen <= 0 or gapLen > MAX_GAP:
    return 0
  if startIdx < order or endIdx + order >= int32(len(frame)):
    return 0

  let L = int(gapLen)
  let P = int(order)
  let rows = L + P

  # 1. Compute known-boundary contribution vector e_known[0 .. rows-1]
  for r in 0 ..< rows:
    var sum = 0.0'f32
    let samplePos = int(startIdx) + r
    for k in 0 .. P:
      let srcIdx = samplePos - k
      if srcIdx < int(startIdx) or srcIdx >= int(endIdx):
        sum += a[k] * frame[srcIdx]
    gKnownErr[r] = sum

  # 2. Form symmetric positive-definite normal matrix H = A_u^T * A_u + reg*I
  #    and RHS b = -A_u^T * e_known
  for i in 0 ..< L:
    var rhsVal = 0.0'f32
    for k in 0 .. P:
      rhsVal -= a[k] * gKnownErr[i + k]
    gRhs[i] = rhsVal

    for j in i ..< L:
      let diff = j - i
      var dot = 0.0'f32
      if diff <= P:
        for k in 0 .. (P - diff):
          dot += a[k] * a[k + diff]
      if i == j:
        dot += 1e-6'f32
      gHessian[i * L + j] = dot
      gHessian[j * L + i] = dot

  # 3. Cholesky decomposition H = C * C^T
  for i in 0 ..< L * L:
    gChol[i] = 0.0'f32

  for i in 0 ..< L:
    for j in 0 .. i:
      var sum = gHessian[i * L + j]
      for k in 0 ..< j:
        sum -= gChol[i * L + k] * gChol[j * L + k]
      if i == j:
        if sum < 1e-9'f32:
          sum = 1e-9'f32
        gChol[i * L + j] = sqrtf(sum)
      else:
        gChol[i * L + j] = sum / gChol[j * L + j]

  # 4. Forward substitution C * y = b
  for i in 0 ..< L:
    var sum = gRhs[i]
    for k in 0 ..< i:
      sum -= gChol[i * L + k] * gSolY[k]
    gSolY[i] = sum / gChol[i * L + i]

  # 5. Back substitution C^T * x = y
  var idx = L - 1
  while idx >= 0:
    var sum = gSolY[idx]
    for k in (idx + 1) ..< L:
      sum -= gChol[k * L + idx] * gSolX[k]
    gSolX[idx] = sum / gChol[idx * L + idx]
    dec idx

  # 6. Write interpolated samples back into frame
  for i in 0 ..< L:
    frame[int(startIdx) + i] = gSolX[i]

  gapLen
