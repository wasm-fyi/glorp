{.push checks: off.}

proc c_sin*(x: float64): float64 {.importc: "sin", header: "math.h".}
proc c_cos*(x: float64): float64 {.importc: "cos", header: "math.h".}
proc c_exp*(x: float64): float64 {.importc: "exp", header: "math.h".}
proc c_log*(x: float64): float64 {.importc: "log", header: "math.h".}
proc c_atan*(x: float64): float64 {.importc: "atan", header: "math.h".}
proc c_sqrt*(x: float64): float64 {.importc: "sqrt", header: "math.h".}
proc c_fabs*(x: float64): float64 {.importc: "fabs", header: "math.h".}

type
  IntegrandFn* = proc(x: float64, param: float64): float64 {.nimcall.}

  RombergResult* = object
    value*: float64
    errEst*: float64
    levelsUsed*: int32
    evals*: int64
    converged*: bool
    tableau*: seq[float64]

proc triIdx*(row: int32, col: int32): int32 {.inline.} =
  (row * (row + 1)) div 2 + col

proc rombergIntegrate*(
  fn: IntegrandFn,
  param: float64,
  a: float64,
  b: float64,
  tol: float64,
  minLevel: int32,
  maxLevel: int32
): RombergResult =
  let totalEntries = triIdx(maxLevel, maxLevel) + 1
  var tab = newSeq[float64](totalEntries)

  var h = b - a
  tab[0] = 0.5 * h * (fn(a, param) + fn(b, param))
  var evals: int64 = 2

  var bestVal = tab[0]
  var bestErr = 1.0e300
  var levelsUsed: int32 = 0
  var converged = false

  var numSub = 1'i32
  for i in 1'i32 .. maxLevel:
    h *= 0.5
    # Compensated (Kahan) summation for midpoint trapezoidal refinement
    var sum = 0.0
    var comp = 0.0
    for k in 0'i32 ..< numSub:
      let x = a + float64(2 * k + 1) * h
      let y = fn(x, param) - comp
      let t = sum + y
      comp = (t - sum) - y
      sum = t
    evals += int64(numSub)
    numSub = numSub * 2

    let rowBase = (i * (i + 1)) div 2
    let prevBase = ((i - 1) * i) div 2
    tab[rowBase] = 0.5 * tab[prevBase] + h * sum

    # Richardson extrapolation across column j = 1 .. i
    var factor = 4.0
    for j in 1'i32 .. i:
      let curr = tab[rowBase + j - 1]
      let prev = tab[prevBase + j - 1]
      tab[rowBase + j] = curr + (curr - prev) / (factor - 1.0)
      factor *= 4.0

    levelsUsed = i
    bestVal = tab[rowBase + i]
    let dDiag = c_fabs(bestVal - tab[prevBase + i - 1])
    let dRow = c_fabs(bestVal - tab[rowBase + i - 1])
    bestErr = if dDiag > dRow: dDiag else: dRow

    let scale = 1.0 + c_fabs(bestVal)
    if i >= minLevel and bestErr <= tol * scale:
      converged = true
      break

  result.value = bestVal
  result.errEst = bestErr
  result.levelsUsed = levelsUsed
  result.evals = evals
  result.converged = converged
  result.tableau = move(tab)
