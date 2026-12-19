{.push checks: off.}

import std/math

type
  CsrMatrix* = object
    n*: int
    rowPtr*: seq[int32]
    colIdx*: seq[int32]
    vals*: seq[float64]

  Ilu0Precond* = object
    n*: int
    diagIdx*: seq[int32]
    luVals*: seq[float64]
    useIlu*: bool
    invDiag*: seq[float64]

proc dotVec*(a, b: openArray[float64]): float64 =
  var s = 0.0
  for i in 0 ..< len(a):
    s += a[i] * b[i]
  s

proc norm2Vec*(a: openArray[float64]): float64 =
  sqrt(dotVec(a, a))

proc matVec*(A: CsrMatrix; x: openArray[float64]; y: var openArray[float64]) =
  for i in 0 ..< A.n:
    var s = 0.0
    let p0 = int(A.rowPtr[i])
    let p1 = int(A.rowPtr[i + 1])
    for p in p0 ..< p1:
      s += A.vals[p] * x[int(A.colIdx[p])]
    y[i] = s

proc buildJacobiPrecond*(A: CsrMatrix): Ilu0Precond =
  result.n = A.n
  result.useIlu = false
  result.invDiag = newSeq[float64](A.n)
  for i in 0 ..< A.n:
    let p0 = int(A.rowPtr[i])
    let p1 = int(A.rowPtr[i + 1])
    var d = 1.0
    for p in p0 ..< p1:
      if int(A.colIdx[p]) == i:
        d = A.vals[p]
        break
    result.invDiag[i] = if abs(d) > 1e-30: 1.0 / d else: 1.0

proc buildIlu0Precond*(A: CsrMatrix): Ilu0Precond =
  let n = A.n
  result.n = n
  result.useIlu = true
  result.diagIdx = newSeq[int32](n)
  result.luVals = A.vals

  var colPos = newSeq[int32](n)
  for i in 0 ..< n:
    colPos[i] = -1'i32

  for i in 0 ..< n:
    let p0 = int(A.rowPtr[i])
    let p1 = int(A.rowPtr[i + 1])
    var dIdx = -1
    for p in p0 ..< p1:
      let c = int(A.colIdx[p])
      colPos[c] = int32(p)
      if c == i:
        dIdx = p
    result.diagIdx[i] = int32(dIdx)

    for p in p0 ..< dIdx:
      let k = int(A.colIdx[p])
      let dK = int(result.diagIdx[k])
      let piv = result.luVals[dK]
      if abs(piv) < 1e-30:
        continue
      let mult = result.luVals[p] / piv
      result.luVals[p] = mult
      let kEnd = int(A.rowPtr[k + 1])
      for q in (dK + 1) ..< kEnd:
        let j = int(A.colIdx[q])
        let pos = int(colPos[j])
        if pos >= 0:
          result.luVals[pos] -= mult * result.luVals[q]

    for p in p0 ..< p1:
      colPos[int(A.colIdx[p])] = -1'i32

proc applyPrecond*(P: Ilu0Precond; A: CsrMatrix; r: openArray[float64]; z: var openArray[float64]) =
  let n = P.n
  if not P.useIlu:
    for i in 0 ..< n:
      z[i] = P.invDiag[i] * r[i]
    return

  # Forward solve L * y = r
  for i in 0 ..< n:
    let p0 = int(A.rowPtr[i])
    let dIdx = int(P.diagIdx[i])
    var s = r[i]
    for p in p0 ..< dIdx:
      s -= P.luVals[p] * z[int(A.colIdx[p])]
    z[i] = s

  # Backward solve U * z = y
  for i in countdown(n - 1, 0):
    let dIdx = int(P.diagIdx[i])
    let p1 = int(A.rowPtr[i + 1])
    var s = z[i]
    for p in (dIdx + 1) ..< p1:
      s -= P.luVals[p] * z[int(A.colIdx[p])]
    let diag = P.luVals[dIdx]
    z[i] = if abs(diag) > 1e-30: s / diag else: s
