proc lemkePivotRowElim(target: ptr float64, pivRow: ptr float64, cols: cint, factor: float64) {.importc: "lemke_pivot_row_elim", cdecl.}

type
  LcpResult* = object
    z*: seq[float64]
    w*: seq[float64]
    basis*: seq[int32]
    pivots*: int
    warmHits*: int
    compErr*: float64
    feasErr*: float64

proc evalResidual(n: int, mMat: seq[float64], qVec: seq[float64], zVec: seq[float64]): (seq[float64], float64, float64) =
  var w = newSeq[float64](n)
  var compErr = 0.0
  var feasErr = 0.0
  for i in 0 ..< n:
    var s = qVec[i]
    let rowOff = i * n
    for j in 0 ..< n:
      s += mMat[rowOff + j] * zVec[j]
    w[i] = s
    if s < 0.0 and -s > feasErr:
      feasErr = -s
    if zVec[i] < 0.0 and -zVec[i] > feasErr:
      feasErr = -zVec[i]
    let prod = abs(s * zVec[i])
    if prod > compErr:
      compErr = prod
  (w, compErr, feasErr)

proc complementVar(v: int32, n: int): int32 =
  if v < int32(n): v + int32(n) else: v - int32(n)

proc pivotTableau(tab: var seq[float64], n: int, cols: int, pivRow: int, enterCol: int) =
  let pOff = pivRow * cols
  let pVal = tab[pOff + enterCol]
  let invP = 1.0 / pVal
  for c in 0 ..< cols:
    tab[pOff + c] *= invP
  tab[pOff + enterCol] = 1.0

  for r in 0 ..< n:
    if r == pivRow:
      continue
    let rOff = r * cols
    let factor = tab[rOff + enterCol]
    if abs(factor) > 1.0e-15:
      lemkePivotRowElim(addr tab[rOff], addr tab[pOff], cint(cols), factor)
      tab[rOff + enterCol] = 0.0

proc lexCompareRows(tab: seq[float64], cols: int, n: int, rA: int, pivA: float64, rB: int, pivB: float64, rhsCol: int): bool =
  ## Returns true if row rA has strictly smaller lexicographic ratio than row rB.
  let ratioA = tab[rA * cols + rhsCol] / pivA
  let ratioB = tab[rB * cols + rhsCol] / pivB
  let diff = ratioA - ratioB
  if abs(diff) > 1.0e-12:
    return diff < 0.0
  # Lexicographic tie-breaking across original slack columns 0..n-1
  for c in 0 ..< n:
    let la = tab[rA * cols + c] / pivA
    let lb = tab[rB * cols + c] / pivB
    let ld = la - lb
    if abs(ld) > 1.0e-12:
      return ld < 0.0
  rA < rB

proc solveLcpLemke*(
  n: int,
  mMat: seq[float64],
  qVec: seq[float64],
  warmBasis: seq[int32],
  warmZ: seq[float64],
  hasWarm: bool
): LcpResult =
  # 1. Check direct warm-start feasibility/complementarity before pivoting
  if hasWarm and warmZ.len == n:
    var zClamped = newSeq[float64](n)
    for i in 0 ..< n:
      zClamped[i] = if warmZ[i] > 0.0: warmZ[i] else: 0.0
    let (wTest, cErr, fErr) = evalResidual(n, mMat, qVec, zClamped)
    if cErr < 1.0e-9 and fErr < 1.0e-9:
      return LcpResult(
        z: zClamped,
        w: wTest,
        basis: warmBasis,
        pivots: 0,
        warmHits: 1,
        compErr: cErr,
        feasErr: fErr
      )

  # Check trivial q >= 0 solution (z = 0, w = q)
  var allNonNeg = true
  for i in 0 ..< n:
    if qVec[i] < -1.0e-12:
      allNonNeg = false
      break
  if allNonNeg:
    var zZero = newSeq[float64](n)
    var bInit = newSeq[int32](n)
    for i in 0 ..< n: bInit[i] = int32(i)
    let (w0, cErr, fErr) = evalResidual(n, mMat, qVec, zZero)
    return LcpResult(z: zZero, w: w0, basis: bInit, pivots: 0, warmHits: 0, compErr: cErr, feasErr: fErr)

  # 2. Build augmented Lemke tableau: [I | -M | -d | q]
  let z0Col = 2 * n
  let rhsCol = 2 * n + 1
  let cols = 2 * n + 2
  var tab = newSeq[float64](n * cols)
  var basis = newSeq[int32](n)

  for r in 0 ..< n:
    let rOff = r * cols
    tab[rOff + r] = 1.0
    basis[r] = int32(r)
    for c in 0 ..< n:
      tab[rOff + n + c] = -mMat[r * n + c]
    # Covering vector d > 0 (adaptive scaling for high-mass-ratio rows)
    let diagScale = max(1.0, abs(mMat[r * n + r]))
    tab[rOff + z0Col] = -diagScale
    tab[rOff + rhsCol] = qVec[r]

  # Optional warm-start principal pivot pre-conditioning:
  # Try pivoting warm-active z_i columns whose complementarity & feasibility stay clean
  var pivots = 0
  var warmHits = 0
  if hasWarm and warmBasis.len == n:
    var canWarmPivot = true
    var activeCount = 0
    for r in 0 ..< n:
      if warmBasis[r] >= int32(n) and warmBasis[r] < int32(2 * n):
        activeCount += 1
    if activeCount > 0 and activeCount <= n:
      var tabTry = tab
      var basisTry = basis
      var wPivots = 0
      for r in 0 ..< n:
        let wb = warmBasis[r]
        if wb >= int32(n) and wb < int32(2 * n):
          let col = int(wb)
          let rowIdx = col - n
          let pv = tabTry[rowIdx * cols + col]
          if abs(pv) > 1.0e-8:
            pivotTableau(tabTry, n, cols, rowIdx, col)
            basisTry[rowIdx] = wb
            wPivots += 1
          else:
            canWarmPivot = false
            break
      if canWarmPivot:
        var feasible = true
        for r in 0 ..< n:
          if tabTry[r * cols + rhsCol] < -1.0e-10:
            feasible = false
            break
        if feasible:
          tab = tabTry
          basis = basisTry
          pivots = wPivots
          warmHits = 1
          var zSol = newSeq[float64](n)
          for r in 0 ..< n:
            let b = basis[r]
            if b >= int32(n) and b < int32(2 * n):
              zSol[int(b) - n] = max(0.0, tab[r * cols + rhsCol])
          let (wOut, cErr, fErr) = evalResidual(n, mMat, qVec, zSol)
          return LcpResult(z: zSol, w: wOut, basis: basis, pivots: pivots, warmHits: warmHits, compErr: cErr, feasErr: fErr)

  # 3. Initial pivot: enter z0Col, leave row minimizing q[r] / (-tab[r, z0Col])
  var initRow = -1
  var worstRatio = 0.0
  for r in 0 ..< n:
    let dVal = -tab[r * cols + z0Col]
    let ratio = tab[r * cols + rhsCol] / dVal
    if initRow < 0 or ratio < worstRatio:
      worstRatio = ratio
      initRow = r

  var leavingVar = basis[initRow]
  pivotTableau(tab, n, cols, initRow, z0Col)
  basis[initRow] = int32(z0Col)
  pivots += 1

  # 4. Lemke complementary pivot loop
  let maxPivots = 8 * n + 32
  while pivots < maxPivots:
    if leavingVar == int32(z0Col):
      break
    let enterCol = int(complementVar(leavingVar, n))
    var bestRow = -1
    for r in 0 ..< n:
      let pVal = tab[r * cols + enterCol]
      if pVal > 1.0e-12:
        if bestRow < 0 or lexCompareRows(tab, cols, n, r, pVal, bestRow, tab[bestRow * cols + enterCol], rhsCol):
          bestRow = r
    if bestRow < 0:
      break
    leavingVar = basis[bestRow]
    pivotTableau(tab, n, cols, bestRow, enterCol)
    basis[bestRow] = int32(enterCol)
    pivots += 1

  var zSol = newSeq[float64](n)
  for r in 0 ..< n:
    let b = basis[r]
    if b >= int32(n) and b < int32(2 * n):
      let val = tab[r * cols + rhsCol]
      zSol[int(b) - n] = if val > 0.0: val else: 0.0

  let (wOut, cErr, fErr) = evalResidual(n, mMat, qVec, zSol)
  LcpResult(z: zSol, w: wOut, basis: basis, pivots: pivots, warmHits: warmHits, compErr: cErr, feasErr: fErr)
