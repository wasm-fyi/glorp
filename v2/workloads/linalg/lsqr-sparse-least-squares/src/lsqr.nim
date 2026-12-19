import std/math
import sparse_pair

proc simd_dot_f64(a, b: ptr float64, n: cint): float64 {.importc.}
proc simd_axpy_f64(alpha: float64, x, y: ptr float64, n: cint) {.importc.}
proc simd_scale_f64(alpha: float64, x: ptr float64, n: cint) {.importc.}

type
  LsqrResult* = object
    x*: seq[float64]
    istop*: int
    iters*: int
    anorm*: float64
    acond*: float64
    rnorm*: float64
    arnorm*: float64
    xnorm*: float64

proc hypot2(a, b: float64): float64 {.inline.} =
  let aa = abs(a)
  let bb = abs(b)
  if aa > bb:
    if aa == 0.0: return 0.0
    let r = bb / aa
    return aa * sqrt(1.0 + r * r)
  else:
    if bb == 0.0: return 0.0
    let r = aa / bb
    return bb * sqrt(1.0 + r * r)

proc norm2Simd(x: openArray[float64]): float64 {.inline.} =
  if x.len == 0:
    return 0.0
  sqrt(simd_dot_f64(unsafeAddr x[0], unsafeAddr x[0], cint(x.len)))

proc scaleSimd(alpha: float64, x: var openArray[float64]) {.inline.} =
  if x.len > 0:
    simd_scale_f64(alpha, addr x[0], cint(x.len))

proc axpySimd(alpha: float64, x: openArray[float64], y: var openArray[float64]) {.inline.} =
  if x.len > 0:
    simd_axpy_f64(alpha, unsafeAddr x[0], addr y[0], cint(x.len))

proc solveLsqr*(
  sp: SparsePair,
  b: openArray[float64],
  damp: float64,
  atol: float64,
  btol: float64,
  conlim: float64,
  itnlim: int
): LsqrResult =
  ## Paige & Saunders LSQR (ACM TOMS Algorithm 583):
  ## Solves min ||A * x - b||_2^2 + damp^2 * ||x||_2^2 using Golub-Kahan
  ## bidiagonalization without forming A^T * A.
  let m = sp.m
  let n = sp.n

  var x = newSeq[float64](n)
  var u = newSeq[float64](m)
  var v = newSeq[float64](n)
  var w = newSeq[float64](n)

  for i in 0 ..< m:
    u[i] = b[i]

  var beta = norm2Simd(u)
  var alpha = 0.0
  if beta > 0.0:
    scaleSimd(1.0 / beta, u)
    aprod2(sp, u, v)
    alpha = norm2Simd(v)
    if alpha > 0.0:
      scaleSimd(1.0 / alpha, v)
      for j in 0 ..< n:
        w[j] = v[j]

  var rhobar = alpha
  var phibar = beta
  var bnorm = beta
  var rnorm = beta
  var arnorm = alpha * beta
  var xnorm = 0.0
  var xxnorm = 0.0
  var z = 0.0
  var cs2 = -1.0
  var sn2 = 0.0
  var ddnorm = 0.0
  var res2 = 0.0
  var bbnorm = 0.0
  var anorm = 0.0
  var acond = 0.0
  var istop = 0
  var itn = 0

  if arnorm <= 0.0:
    return LsqrResult(
      x: x, istop: 0, iters: 0, anorm: 0.0, acond: 0.0,
      rnorm: rnorm, arnorm: 0.0, xnorm: 0.0
    )

  let ctol = if conlim > 0.0: 1.0 / conlim else: 0.0
  let dampsq = damp * damp

  while itn < itnlim:
    inc itn

    # Golub-Kahan bidiagonalization step:
    # u = A * v - alpha * u
    scaleSimd(-alpha, u)
    aprod1(sp, v, u)
    beta = norm2Simd(u)
    if beta > 0.0:
      scaleSimd(1.0 / beta, u)
      bbnorm += alpha * alpha + beta * beta + dampsq
      # v = A^T * u - beta * v
      scaleSimd(-beta, v)
      aprod2(sp, u, v)
      alpha = norm2Simd(v)
      if alpha > 0.0:
        scaleSimd(1.0 / alpha, v)

    # Apply damping via plane rotation eliminating damp on [rhobar; damp]
    var rhobar1 = rhobar
    var psi = 0.0
    if damp > 0.0:
      rhobar1 = hypot2(rhobar, damp)
      let cs1 = rhobar / rhobar1
      let sn1 = damp / rhobar1
      psi = sn1 * phibar
      phibar = cs1 * phibar

    # Plane rotation (cs, sn) to zero beta in [rhobar1; beta]
    let rho = hypot2(rhobar1, beta)
    let cs = rhobar1 / rho
    let sn = beta / rho
    let theta = sn * alpha
    rhobar = -cs * alpha
    let phi = cs * phibar
    phibar = sn * phibar
    let tau = sn * phi

    # Update x and w
    let t1 = phi / rho
    let t2 = -theta / rho
    axpySimd(t1, w, x)
    # w = v + t2 * w
    scaleSimd(t2, w)
    axpySimd(1.0, v, w)

    # Track ||w||^2 / rho^2 for cond(A) estimate and ||x||
    let dkNorm2 = simd_dot_f64(addr w[0], addr w[0], cint(n)) / (rho * rho)
    ddnorm += dkNorm2

    # Orthogonal rotation updating ||x|| estimate
    let delta = sn2 * rho
    let gambar = -cs2 * rho
    let rhs = phi - delta * z
    let zbar = rhs / gambar
    xnorm = sqrt(xxnorm + zbar * zbar)
    let gamma = hypot2(gambar, theta)
    cs2 = gambar / gamma
    sn2 = theta / gamma
    z = rhs / gamma
    xxnorm += z * z

    anorm = sqrt(bbnorm)
    acond = anorm * sqrt(ddnorm)
    let res1 = phibar * phibar
    res2 += psi * psi
    rnorm = sqrt(res1 + res2)
    arnorm = alpha * abs(tau)

    let test1 = rnorm / bnorm
    let test2 = if anorm > 0.0 and rnorm > 0.0: arnorm / (anorm * rnorm) else: 0.0
    let test3 = 1.0 / (if acond > 0.0: acond else: 1.0)
    let rtol = btol + atol * anorm * xnorm / bnorm

    if itn >= itnlim: istop = 7
    if 1.0 + test3 <= 1.0: istop = 6
    if 1.0 + test2 <= 1.0: istop = 5
    if 1.0 + test1 <= 1.0: istop = 4
    if test3 <= ctol: istop = 3
    if test2 <= atol: istop = 2
    if test1 <= rtol: istop = 1
    if istop != 0:
      break

  LsqrResult(
    x: x,
    istop: istop,
    iters: itn,
    anorm: anorm,
    acond: acond,
    rnorm: rnorm,
    arnorm: arnorm,
    xnorm: xnorm
  )
