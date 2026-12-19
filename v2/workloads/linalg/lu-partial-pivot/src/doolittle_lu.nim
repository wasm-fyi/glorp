proc simd_lu_elim_row(rowI, rowK: ptr float64, mult: float64, startCol, n: cint) {.importc.}
proc simd_dot_row(a, b: ptr float64, n: cint): float64 {.importc.}

type
  DenseLU* = object
    n*: int
    lu*: seq[float64]
    piv*: seq[int32]
    pivSwaps*: int
    singular*: bool

proc factorDoolittleLU*(a: openArray[float64], n: int): DenseLU =
  ## Row-major Doolittle LU factorization with partial row pivoting: P * A = L * U.
  var lu = newSeq[float64](n * n)
  for i in 0 ..< n * n:
    lu[i] = a[i]

  var piv = newSeq[int32](n)
  for i in 0 ..< n:
    piv[i] = int32(i)

  var swaps = 0
  var singular = false

  for k in 0 ..< n:
    var bestRow = k
    var bestVal = abs(lu[k * n + k])
    for i in (k + 1) ..< n:
      let v = abs(lu[i * n + k])
      if v > bestVal:
        bestVal = v
        bestRow = i

    if bestVal <= 1.0e-15:
      singular = true
      break

    if bestRow != k:
      let rk = k * n
      let rb = bestRow * n
      for j in 0 ..< n:
        let tmp = lu[rk + j]
        lu[rk + j] = lu[rb + j]
        lu[rb + j] = tmp
      let tp = piv[k]
      piv[k] = piv[bestRow]
      piv[bestRow] = tp
      inc swaps

    let rk = k * n
    let invPivot = 1.0 / lu[rk + k]
    for i in (k + 1) ..< n:
      let ri = i * n
      let mult = lu[ri + k] * invPivot
      lu[ri + k] = mult
      if k + 1 < n:
        simd_lu_elim_row(addr lu[ri], addr lu[rk], mult, cint(k + 1), cint(n))

  DenseLU(n: n, lu: lu, piv: piv, pivSwaps: swaps, singular: singular)

proc solveDoolittleLU*(fac: DenseLU, b: openArray[float64]): seq[float64] =
  let n = fac.n
  var x = newSeq[float64](n)
  for i in 0 ..< n:
    x[i] = b[int(fac.piv[i])]

  # Forward substitution: L * y = P * b (L has unit diagonal)
  for i in 1 ..< n:
    let ri = i * n
    let dot = simd_dot_row(unsafeAddr fac.lu[ri], addr x[0], cint(i))
    x[i] -= dot

  # Backward substitution: U * x = y
  for ii in countdown(n - 1, 0):
    let ri = ii * n
    var sum = x[ii]
    for j in (ii + 1) ..< n:
      sum -= fac.lu[ri + j] * x[j]
    x[ii] = sum / fac.lu[ri + ii]

  x

proc refineOnce*(a: openArray[float64], fac: DenseLU, b: openArray[float64], x: var seq[float64]) =
  let n = fac.n
  var r = newSeq[float64](n)
  for i in 0 ..< n:
    let ax = simd_dot_row(unsafeAddr a[i * n], addr x[0], cint(n))
    r[i] = b[i] - ax
  let dx = solveDoolittleLU(fac, r)
  for i in 0 ..< n:
    x[i] += dx[i]

proc maxResidualInf*(a: openArray[float64], b: openArray[float64], x: openArray[float64], n: int): float64 =
  var m = 0.0
  for i in 0 ..< n:
    let ax = simd_dot_row(unsafeAddr a[i * n], unsafeAddr x[0], cint(n))
    let d = abs(ax - b[i])
    if d > m:
      m = d
  m
