{.push checks: off.}

import mathdet
import laplacian

type
  DetWorkspace* = object
    modMat*: array[MaxN * MaxN, uint64]
    fMat*: array[MaxN * MaxN, float64]

proc extractCofactorMod(lap: LaplacianMatrix, skipIdx: int32, prime: uint64, dst: var array[MaxN * MaxN, uint64]): int32 =
  let n = lap.n
  let m = n - 1
  var rDst: int32 = 0
  for r in 0 ..< n:
    if r == skipIdx: continue
    var cDst: int32 = 0
    for c in 0 ..< n:
      if c == skipIdx: continue
      dst[rDst * m + cDst] = modNorm(lap.data[r * n + c], prime)
      inc cDst
    inc rDst
  m

proc extractCofactorF64(lap: LaplacianMatrix, skipIdx: int32, dst: var array[MaxN * MaxN, float64]): int32 =
  let n = lap.n
  let m = n - 1
  var rDst: int32 = 0
  for r in 0 ..< n:
    if r == skipIdx: continue
    var cDst: int32 = 0
    for c in 0 ..< n:
      if c == skipIdx: continue
      dst[rDst * m + cDst] = float64(lap.data[r * n + c])
      inc cDst
    inc rDst
  m

proc detModPrime*(lap: LaplacianMatrix, skipIdx: int32, prime: uint64, ws: var DetWorkspace): uint64 =
  if lap.n <= 1: return 1'u64
  let m = extractCofactorMod(lap, skipIdx, prime, ws.modMat)
  var det = 1'u64

  for i in 0 ..< m:
    var piv = i
    while piv < m and ws.modMat[piv * m + i] == 0'u64:
      inc piv
    if piv == m:
      return 0'u64
    if piv != i:
      for col in i ..< m:
        let tmp = ws.modMat[i * m + col]
        ws.modMat[i * m + col] = ws.modMat[piv * m + col]
        ws.modMat[piv * m + col] = tmp
      det = (prime - det) mod prime

    let diag = ws.modMat[i * m + i]
    det = (det * diag) mod prime
    let invDiag = modInv(diag, prime)

    for r in (i + 1) ..< m:
      let entry = ws.modMat[r * m + i]
      if entry == 0'u64: continue
      let factor = (entry * invDiag) mod prime
      ws.modMat[r * m + i] = 0'u64
      for col in (i + 1) ..< m:
        let sub = (factor * ws.modMat[i * m + col]) mod prime
        let cur = ws.modMat[r * m + col]
        ws.modMat[r * m + col] = if cur >= sub: cur - sub else: cur + prime - sub

  det

proc logDetF64*(lap: LaplacianMatrix, skipIdx: int32, ws: var DetWorkspace): float64 =
  if lap.n <= 1: return 0.0
  let m = extractCofactorF64(lap, skipIdx, ws.fMat)
  var logSum = 0.0

  for i in 0 ..< m:
    var piv = i
    var maxVal = absDet(ws.fMat[i * m + i])
    for r in (i + 1) ..< m:
      let v = absDet(ws.fMat[r * m + i])
      if v > maxVal:
        maxVal = v
        piv = r
    if maxVal <= 1e-12:
      return -1e300
    if piv != i:
      for col in i ..< m:
        let tmp = ws.fMat[i * m + col]
        ws.fMat[i * m + col] = ws.fMat[piv * m + col]
        ws.fMat[piv * m + col] = tmp

    let diag = ws.fMat[i * m + i]
    logSum += lnDet(absDet(diag))
    let invDiag = 1.0 / diag

    for r in (i + 1) ..< m:
      let factor = ws.fMat[r * m + i] * invDiag
      if factor == 0.0: continue
      ws.fMat[r * m + i] = 0.0
      for col in (i + 1) ..< m:
        ws.fMat[r * m + col] -= factor * ws.fMat[i * m + col]

  logSum
