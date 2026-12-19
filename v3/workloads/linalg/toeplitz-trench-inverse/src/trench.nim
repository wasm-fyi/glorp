import std/math

proc trenchBorderRow*(dst, prev, u, uRev: ptr float64, n: cint, cPos, cNeg: float64) {.
  importc: "trench_border_row", cdecl.}

proc trenchDotTail*(a, b: ptr float64, length: cint): float64 {.
  importc: "trench_dot_tail", cdecl.}

proc trenchTrap*() {.importc: "trench_trap", cdecl, noreturn.}

type
  TrenchInverse* = object
    n*: int
    inv*: seq[float64]     # n x n explicit inverse T^-1
    gamma*: float64        # (T^-1)[0, 0]
    minBeta*: float64      # minimum Levinson Schur complement beta encountered

proc trenchInvert*(tGen: seq[float64]): TrenchInverse =
  ## Constructs the explicit inverse B = T_n^-1 in O(n^2) via Levinson-Durbin +
  ## Trench persymmetric Gohberg-Semencul border recursions.
  let n = tGen.len
  if n <= 0 or abs(tGen[0]) < 1e-15:
    trenchTrap()

  let t0 = tGen[0]
  if n == 1:
    return TrenchInverse(n: 1, inv: @[1.0 / t0], gamma: 1.0 / t0, minBeta: 1.0)

  var r = newSeq[float64](n - 1)
  for i in 0 ..< (n - 1):
    r[i] = tGen[i + 1] / t0

  # Levinson-Durbin Yule-Walker solve: T_{n-1} y = -r
  var y = newSeq[float64](n - 1)
  var z = newSeq[float64](n - 1)
  y[0] = -r[0]
  var beta = 1.0
  var alpha = -r[0]
  var minBeta = 1.0

  for k in 1 ..< (n - 1):
    beta = (1.0 - alpha * alpha) * beta
    if abs(beta) < 1e-14:
      trenchTrap()
    if abs(beta) < minBeta:
      minBeta = abs(beta)

    var s = r[k]
    for i in 0 ..< k:
      s += r[k - 1 - i] * y[i]
    let mu = -s / beta

    for i in 0 ..< k:
      z[i] = y[i] + mu * y[k - 1 - i]
    z[k] = mu
    for i in 0 .. k:
      y[i] = z[i]
    alpha = mu

  let betaFinal = (1.0 - alpha * alpha) * beta
  if abs(betaFinal) < 1e-14:
    trenchTrap()
  if abs(betaFinal) < minBeta:
    minBeta = abs(betaFinal)

  let gamma = 1.0 / betaFinal
  var u = newSeq[float64](n)
  u[0] = gamma
  for i in 1 ..< n:
    u[i] = gamma * y[i - 1]

  var uRev = newSeq[float64](n)
  for j in 1 ..< n:
    uRev[j] = u[n - j]

  var inv = newSeq[float64](n * n)
  for j in 0 ..< n:
    inv[j] = u[j]
    inv[j * n] = u[j]

  let invGamma = 1.0 / gamma
  for i in 1 ..< n:
    let cPos = invGamma * u[i]
    let cNeg = invGamma * u[n - i]
    trenchBorderRow(
      addr inv[i * n],
      addr inv[(i - 1) * n],
      addr u[0],
      addr uRev[0],
      cint(n),
      cPos,
      cNeg
    )

  # Unscale by 1 / t0
  if t0 != 1.0:
    let invT0 = 1.0 / t0
    for idx in 0 ..< (n * n):
      inv[idx] *= invT0

  TrenchInverse(n: n, inv: inv, gamma: gamma / t0, minBeta: minBeta)

proc verifyTrenchResiduals*(tGen: seq[float64], res: TrenchInverse): (float64, float64, float64) =
  ## Returns (relMatMulErr, symErr, persymErr)
  let n = res.n
  var tNorm2 = 0.0
  var diff2 = 0.0
  var tRow = newSeq[float64](n)

  for i in 0 ..< n:
    for k in 0 ..< n:
      let tv = tGen[abs(i - k)]
      tRow[k] = tv
      tNorm2 += tv * tv

    for j in 0 ..< n:
      # Dot of T[i, :] and B[:, j] (using symmetry of B -> B[j, :])
      let prod = trenchDotTail(addr tRow[0], addr res.inv[j * n], cint(n))
      let target = if i == j: 1.0 else: 0.0
      let d = prod - target
      diff2 += d * d

  var sym2 = 0.0
  var persym2 = 0.0
  for i in 0 ..< n:
    for j in 0 ..< n:
      let bij = res.inv[i * n + j]
      let bji = res.inv[j * n + i]
      let bp = res.inv[(n - 1 - j) * n + (n - 1 - i)]
      let ds = bij - bji
      let dp = bij - bp
      sym2 += ds * ds
      persym2 += dp * dp

  (sqrt(diff2) / max(1.0, sqrt(tNorm2)), sqrt(sym2), sqrt(persym2))
