{.push checks: off.}

proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

type
  Mat4* = array[4, array[4, float64]]
  Vec4* = array[4, float64]
  Mat6* = array[6, array[6, float64]]
  Vec6* = array[6, float64]

proc solveLinear4*(aIn: Mat4, bIn: Vec4, xOut: var Vec4): bool =
  var a = aIn
  var b = bIn
  for col in 0 ..< 4:
    var piv = col
    var best = c_fabs(a[col][col])
    for r in (col + 1) ..< 4:
      let v = c_fabs(a[r][col])
      if v > best:
        best = v
        piv = r
    if best < 1e-15:
      return false
    if piv != col:
      for c in col ..< 4:
        let tmp = a[col][c]
        a[col][c] = a[piv][c]
        a[piv][c] = tmp
      let tb = b[col]
      b[col] = b[piv]
      b[piv] = tb
    let invDiag = 1.0 / a[col][col]
    for r in (col + 1) ..< 4:
      let factor = a[r][col] * invDiag
      if factor != 0.0:
        a[r][col] = 0.0
        for c in (col + 1) ..< 4:
          a[r][c] -= factor * a[col][c]
        b[r] -= factor * b[col]
  for r in countdown(3, 0):
    var s = b[r]
    for c in (r + 1) ..< 4:
      s -= a[r][c] * xOut[c]
    xOut[r] = s / a[r][r]
  true

proc solveLinear6*(aIn: Mat6, bIn: Vec6, xOut: var Vec6): bool =
  var a = aIn
  var b = bIn
  for col in 0 ..< 6:
    var piv = col
    var best = c_fabs(a[col][col])
    for r in (col + 1) ..< 6:
      let v = c_fabs(a[r][col])
      if v > best:
        best = v
        piv = r
    if best < 1e-15:
      return false
    if piv != col:
      for c in col ..< 6:
        let tmp = a[col][c]
        a[col][c] = a[piv][c]
        a[piv][c] = tmp
      let tb = b[col]
      b[col] = b[piv]
      b[piv] = tb
    let invDiag = 1.0 / a[col][col]
    for r in (col + 1) ..< 6:
      let factor = a[r][col] * invDiag
      if factor != 0.0:
        a[r][col] = 0.0
        for c in (col + 1) ..< 6:
          a[r][c] -= factor * a[col][c]
        b[r] -= factor * b[col]
  for r in countdown(5, 0):
    var s = b[r]
    for c in (r + 1) ..< 6:
      s -= a[r][c] * xOut[c]
    xOut[r] = s / a[r][r]
  true
