# Dense MNA linear solver with partial pivoting and iterative refinement.

import math_det
import types

proc luSolveCore(
  n: int32,
  A: var array[MAX_UNKNOWNS, array[MAX_UNKNOWNS, float64]],
  b: var array[MAX_UNKNOWNS, float64],
  x: var array[MAX_UNKNOWNS, float64]
): bool =
  for col in 0 ..< n:
    var pivRow = col
    var maxAbs = detFabs(A[col][col])
    for row in (col + 1) ..< n:
      let v = detFabs(A[row][col])
      if v > maxAbs:
        maxAbs = v
        pivRow = row
    if maxAbs < 1.0e-18:
      return false
    if pivRow != col:
      for j in col ..< n:
        let tmp = A[col][j]
        A[col][j] = A[pivRow][j]
        A[pivRow][j] = tmp
      let tb = b[col]
      b[col] = b[pivRow]
      b[pivRow] = tb

    let invPiv = 1.0 / A[col][col]
    for row in (col + 1) ..< n:
      let fac = A[row][col] * invPiv
      if fac == 0.0:
        continue
      A[row][col] = 0.0
      for j in (col + 1) ..< n:
        A[row][j] -= fac * A[col][j]
      b[row] -= fac * b[col]

  for i in countdown(n - 1, 0):
    var sum = b[i]
    for j in (i + 1) ..< n:
      sum -= A[i][j] * x[j]
    x[i] = sum / A[i][i]
  return true

proc solveMNA*(c: var Circuit): bool =
  let n = c.nUnknowns
  # Keep a backup for one step of iterative refinement
  for i in 0 ..< n:
    c.rhsBackup[i] = c.rhs[i]
    for j in 0 ..< n:
      c.matBackup[i][j] = c.matA[i][j]

  if not luSolveCore(n, c.matA, c.rhs, c.sol):
    return false

  # Compute residual r = b - A*x
  var maxRes = 0.0
  for i in 0 ..< n:
    var ax = 0.0
    for j in 0 ..< n:
      ax += c.matBackup[i][j] * c.sol[j]
    let r = c.rhsBackup[i] - ax
    c.resid[i] = r
    let ar = detFabs(r)
    if ar > maxRes:
      maxRes = ar

  if maxRes > 1.0e-11:
    # Restore A and solve A * deltaX = resid
    for i in 0 ..< n:
      for j in 0 ..< n:
        c.matA[i][j] = c.matBackup[i][j]
    if luSolveCore(n, c.matA, c.resid, c.deltaX):
      for i in 0 ..< n:
        c.sol[i] += c.deltaX[i]
  return true
