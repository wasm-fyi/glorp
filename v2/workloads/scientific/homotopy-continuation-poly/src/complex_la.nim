import std/math

type
  Complex64* {.bycopy.} = object
    re*: float64
    im*: float64

proc simd_cmat_elim_row(rowI, rowK: ptr Complex64, factor: Complex64, startCol, n: cint) {.importc.}
proc simd_cdot(a, b: ptr Complex64, n: cint): Complex64 {.importc.}

proc c64*(re: float64, im: float64 = 0.0): Complex64 {.inline.} =
  Complex64(re: re, im: im)

proc `+`*(a, b: Complex64): Complex64 {.inline.} =
  Complex64(re: a.re + b.re, im: a.im + b.im)

proc `-`*(a, b: Complex64): Complex64 {.inline.} =
  Complex64(re: a.re - b.re, im: a.im - b.im)

proc `-`*(a: Complex64): Complex64 {.inline.} =
  Complex64(re: -a.re, im: -a.im)

proc `*`*(a, b: Complex64): Complex64 {.inline.} =
  Complex64(re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re)

proc `*`*(s: float64, a: Complex64): Complex64 {.inline.} =
  Complex64(re: s * a.re, im: s * a.im)

proc `/`*(a, b: Complex64): Complex64 {.inline.} =
  let den = b.re * b.re + b.im * b.im
  Complex64(
    re: (a.re * b.re + a.im * b.im) / den,
    im: (a.im * b.re - a.re * b.im) / den
  )

proc abs2*(a: Complex64): float64 {.inline.} =
  a.re * a.re + a.im * a.im

proc absC*(a: Complex64): float64 {.inline.} =
  sqrt(a.re * a.re + a.im * a.im)

proc powInt*(a: Complex64, e: int): Complex64 {.inline.} =
  if e <= 0:
    return c64(1.0, 0.0)
  var res = c64(1.0, 0.0)
  var base = a
  var k = e
  while k > 0:
    if (k and 1) != 0:
      res = res * base
    k = k shr 1
    if k > 0:
      base = base * base
  res

proc cRoot*(r: Complex64, deg: int, k: int): Complex64 =
  ## k-th principal root of r^(1/deg)
  let mag = pow(absC(r), 1.0 / float64(deg))
  let ang = (arctan2(r.im, r.re) + 2.0 * PI * float64(k)) / float64(deg)
  c64(mag * cos(ang), mag * sin(ang))

proc norm2Vec*(v: openArray[Complex64]): float64 =
  var s = 0.0
  for i in 0 ..< v.len:
    s += abs2(v[i])
  sqrt(s)

proc normInfVec*(v: openArray[Complex64]): float64 =
  var m = 0.0
  for i in 0 ..< v.len:
    let a = absC(v[i])
    if a > m: m = a
  m

proc cmatDot*(a: openArray[Complex64], b: openArray[Complex64], n: int): Complex64 {.inline.} =
  simd_cdot(unsafeAddr a[0], unsafeAddr b[0], cint(n))

proc solveComplexLinear*(matIn: openArray[Complex64], rhsIn: openArray[Complex64], n: int, xOut: var seq[Complex64]): bool =
  ## Dense complex Gaussian elimination with partial pivoting and SIMD128 row elimination.
  var a = newSeq[Complex64](n * n)
  var b = newSeq[Complex64](n)
  for i in 0 ..< n * n:
    a[i] = matIn[i]
  for i in 0 ..< n:
    b[i] = rhsIn[i]

  for k in 0 ..< n:
    var piv = k
    var maxAbs = abs2(a[k * n + k])
    for i in k + 1 ..< n:
      let cand = abs2(a[i * n + k])
      if cand > maxAbs:
        maxAbs = cand
        piv = i
    if maxAbs < 1.0e-28:
      return false
    if piv != k:
      for j in k ..< n:
        let tmp = a[k * n + j]
        a[k * n + j] = a[piv * n + j]
        a[piv * n + j] = tmp
      let tmpB = b[k]
      b[k] = b[piv]
      b[piv] = tmpB

    let akk = a[k * n + k]
    let rowK = unsafeAddr a[k * n]
    for i in k + 1 ..< n:
      let factor = a[i * n + k] / akk
      if abs2(factor) > 0.0:
        a[i * n + k] = c64(0.0, 0.0)
        if k + 1 < n:
          simd_cmat_elim_row(unsafeAddr a[i * n], rowK, factor, cint(k + 1), cint(n))
        b[i] = b[i] - factor * b[k]

  xOut.setLen(n)
  for i in countdown(n - 1, 0):
    var sum = b[i]
    for j in i + 1 ..< n:
      sum = sum - a[i * n + j] * xOut[j]
    xOut[i] = sum / a[i * n + i]
  true
