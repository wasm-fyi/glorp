{.push checks: off.}

# Banded & Cyclic Tridiagonal Linear Solvers for Spiro Newton-Raphson & Hobby Splines

const
  MAX_N* = 128
  BAND_HALF* = 5
  BAND_WIDTH* = 11 # [j - 5 .. j + 5]

type
  BandMat* = object
    a*: array[MAX_N, array[BAND_WIDTH, float64]]
    al*: array[MAX_N, array[BAND_HALF, float64]]

proc c_fabs(x: float64): float64 {.importc: "spiro_fabs".}

proc banbks*(m: ptr BandMat, perm: ptr array[MAX_N, int32], n: int, v: ptr array[MAX_N, float64]) =
  var l = BAND_HALF
  for k in 0..<n:
    let i = int(perm[k])
    if i != k:
      let tmp = v[k]
      v[k] = v[i]
      v[i] = tmp
    if l < n:
      inc l
    for ii in (k + 1)..<l:
      v[ii] -= m.al[k][ii - k - 1] * v[k]

  l = 1
  for k in countdown(n - 1, 0):
    var dum = v[k]
    for i in 1..<l:
      dum -= m.a[k][i] * v[k + i]
    v[k] = dum / m.a[k][0]
    if l < BAND_WIDTH:
      inc l

proc bandec*(m: ptr BandMat, perm: ptr array[MAX_N, int32], n: int) =
  let mm = BAND_WIDTH
  var l = BAND_HALF
  for i in 0..<BAND_HALF:
    let l1 = BAND_HALF - i
    for j in l1..<mm:
      m.a[i][j - l1] = m.a[i][j]
    for j in (mm - l1)..<mm:
      m.a[i][j] = 0.0

  l = BAND_HALF
  for k in 0..<n:
    var dum = m.a[k][0]
    var i = k
    if l < n:
      inc l
    for j in (k + 1)..<l:
      let absV = c_fabs(m.a[j][0])
      if absV > c_fabs(dum):
        dum = m.a[j][0]
        i = j
    perm[k] = int32(i)
    if dum == 0.0:
      m.a[k][0] = 1e-20
    if i != k:
      for j in 0..<mm:
        let tmp = m.a[k][j]
        m.a[k][j] = m.a[i][j]
        m.a[i][j] = tmp
    for ii in (k + 1)..<l:
      let fac = m.a[ii][0] / m.a[k][0]
      m.al[k][ii - k - 1] = fac
      for j in 1..<mm:
        m.a[ii][j - 1] = m.a[ii][j] - fac * m.a[k][j]
      m.a[ii][mm - 1] = 0.0

# Solve tridiagonal system A*x = d (in-place into d)
proc solveTridiagonal*(a, b, c, d: ptr array[MAX_N, float64], n: int) =
  if n <= 0: return
  if n == 1:
    d[0] = d[0] / b[0]
    return
  var cPrime: array[MAX_N, float64]
  var dPrime: array[MAX_N, float64]
  cPrime[0] = c[0] / b[0]
  dPrime[0] = d[0] / b[0]
  for i in 1..<n:
    let denom = b[i] - a[i] * cPrime[i - 1]
    let inv = if c_fabs(denom) > 1e-18: 1.0 / denom else: 1.0 / 1e-18
    cPrime[i] = c[i] * inv
    dPrime[i] = (d[i] - a[i] * dPrime[i - 1]) * inv
  d[n - 1] = dPrime[n - 1]
  for i in countdown(n - 2, 0):
    d[i] = dPrime[i] - cPrime[i] * d[i + 1]

# Solve cyclic tridiagonal system via Sherman-Morrison formula
proc solveCyclicTridiagonal*(a, b, c, d: ptr array[MAX_N, float64], n: int) =
  if n <= 2:
    solveTridiagonal(a, b, c, d, n)
    return
  let gamma = -b[0]
  var bMod: array[MAX_N, float64]
  var uVec: array[MAX_N, float64]
  var yVec: array[MAX_N, float64]
  for i in 0..<n:
    bMod[i] = b[i]
    uVec[i] = 0.0
    yVec[i] = d[i]
  bMod[0] = b[0] - gamma
  bMod[n - 1] = b[n - 1] - (a[0] * c[n - 1]) / gamma
  uVec[0] = gamma
  uVec[n - 1] = c[n - 1]

  solveTridiagonal(a, addr bMod, c, addr yVec, n)
  solveTridiagonal(a, addr bMod, c, addr uVec, n)

  let num = yVec[0] + (a[0] / gamma) * yVec[n - 1]
  let den = 1.0 + uVec[0] + (a[0] / gamma) * uVec[n - 1]
  let fact = if c_fabs(den) > 1e-18: num / den else: 0.0
  for i in 0..<n:
    d[i] = yVec[i] - fact * uVec[i]
