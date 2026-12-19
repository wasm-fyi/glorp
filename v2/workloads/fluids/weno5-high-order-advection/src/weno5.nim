{.push checks: off.}

proc c_sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_exp*(x: float64): float64 {.importc: "exp", header: "<math.h>".}
proc c_sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_fabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

const
  WenoEps* = 1.0e-6
  Inv12* = 13.0 / 12.0
  Inv4* = 0.25
  Inv6* = 1.0 / 6.0

# 5th-order WENO-JS reconstruction at cell interface i+1/2 from left-biased stencil
# (v_{i-2}, v_{i-1}, v_i, v_{i+1}, v_{i+2}) -> f^+_{i+1/2}
proc weno5Left*(vm2, vm1, v0, vp1, vp2: float64): float64 {.inline.} =
  let d0a = vm2 - 2.0 * vm1 + v0
  let d0b = vm2 - 4.0 * vm1 + 3.0 * v0
  let beta0 = Inv12 * d0a * d0a + Inv4 * d0b * d0b

  let d1a = vm1 - 2.0 * v0 + vp1
  let d1b = vm1 - vp1
  let beta1 = Inv12 * d1a * d1a + Inv4 * d1b * d1b

  let d2a = v0 - 2.0 * vp1 + vp2
  let d2b = 3.0 * v0 - 4.0 * vp1 + vp2
  let beta2 = Inv12 * d2a * d2a + Inv4 * d2b * d2b

  let e0 = WenoEps + beta0
  let e1 = WenoEps + beta1
  let e2 = WenoEps + beta2

  let a0 = 0.1 / (e0 * e0)
  let a1 = 0.6 / (e1 * e1)
  let a2 = 0.3 / (e2 * e2)
  let invSum = 1.0 / (a0 + a1 + a2)

  let q0 = (2.0 * vm2 - 7.0 * vm1 + 11.0 * v0) * Inv6
  let q1 = (-vm1 + 5.0 * v0 + 2.0 * vp1) * Inv6
  let q2 = (2.0 * v0 + 5.0 * vp1 - vp2) * Inv6

  (a0 * q0 + a1 * q1 + a2 * q2) * invSum

# Right-biased reconstruction at interface i+1/2 uses mirrored stencil:
# (v_{i+3}, v_{i+2}, v_{i+1}, v_i, v_{i-1}) -> f^-_{i+1/2}
proc weno5Right*(vm1, v0, vp1, vp2, vp3: float64): float64 {.inline.} =
  weno5Left(vp3, vp2, vp1, v0, vm1)

# 1D Burgers / nonlinear shock-capturing spatial operator L(u) = -d(f(u))/dx
# using global Lax-Friedrichs flux splitting f^{\pm}(u) = 0.5 * (f(u) \pm alpha * u)
const
  N1D* = 256
  Grid2D* = 64
  N2D* = Grid2D * Grid2D

type
  Field1D* = array[N1D, float64]
  Field2D* = array[N2D, float64]

proc wrap1D(i: int): int {.inline.} =
  (i + N1D) and (N1D - 1)

proc rhsBurgers1D*(u: ptr Field1D; rhs: ptr Field1D; dx: float64) =
  var fPlus: Field1D
  var fMinus: Field1D

  var maxAlpha = 0.0
  for i in 0 ..< N1D:
    let a = c_fabs(u[i])
    if a > maxAlpha: maxAlpha = a
  if maxAlpha < 0.25: maxAlpha = 0.25

  for i in 0 ..< N1D:
    let ui = u[i]
    let flux = 0.5 * ui * ui
    fPlus[i] = 0.5 * (flux + maxAlpha * ui)
    fMinus[i] = 0.5 * (flux - maxAlpha * ui)

  var fHat: Field1D
  for i in 0 ..< N1D:
    let im2 = wrap1D(i - 2)
    let im1 = wrap1D(i - 1)
    let ip1 = wrap1D(i + 1)
    let ip2 = wrap1D(i + 2)
    let ip3 = wrap1D(i + 3)

    let fp = weno5Left(fPlus[im2], fPlus[im1], fPlus[i], fPlus[ip1], fPlus[ip2])
    let fm = weno5Right(fMinus[im1], fMinus[i], fMinus[ip1], fMinus[ip2], fMinus[ip3])
    fHat[i] = fp + fm

  let invDx = 1.0 / dx
  for i in 0 ..< N1D:
    let im1 = wrap1D(i - 1)
    rhs[i] = -(fHat[i] - fHat[im1]) * invDx

# 2D WENO5 advection operator for incompressible shear / solid-body rotation velocity (vx, vy)
proc wrap2D(k: int): int {.inline.} =
  (k + Grid2D) and (Grid2D - 1)

proc idx2(x, y: int): int {.inline.} =
  y * Grid2D + x

proc rhsAdvect2D*(q, vx, vy, rhs: ptr Field2D; dx: float64) =
  let invDx = 1.0 / dx
  var fluxX: Field2D
  var fluxY: Field2D

  # X-sweep interface fluxes f_{i+1/2, j}
  for y in 0 ..< Grid2D:
    let row = y * Grid2D
    for x in 0 ..< Grid2D:
      let xm2 = wrap2D(x - 2)
      let xm1 = wrap2D(x - 1)
      let xp1 = wrap2D(x + 1)
      let xp2 = wrap2D(x + 2)
      let xp3 = wrap2D(x + 3)

      let uFace = 0.5 * (vx[row + x] + vx[row + xp1])
      var qFace: float64
      if uFace >= 0.0:
        qFace = weno5Left(q[row + xm2], q[row + xm1], q[row + x], q[row + xp1], q[row + xp2])
      else:
        qFace = weno5Right(q[row + xm1], q[row + x], q[row + xp1], q[row + xp2], q[row + xp3])
      fluxX[row + x] = uFace * qFace

  # Y-sweep interface fluxes g_{i, j+1/2}
  for y in 0 ..< Grid2D:
    let ym2 = wrap2D(y - 2) * Grid2D
    let ym1 = wrap2D(y - 1) * Grid2D
    let y0  = y * Grid2D
    let yp1 = wrap2D(y + 1) * Grid2D
    let yp2 = wrap2D(y + 2) * Grid2D
    let yp3 = wrap2D(y + 3) * Grid2D
    for x in 0 ..< Grid2D:
      let vFace = 0.5 * (vy[y0 + x] + vy[yp1 + x])
      var qFace: float64
      if vFace >= 0.0:
        qFace = weno5Left(q[ym2 + x], q[ym1 + x], q[y0 + x], q[yp1 + x], q[yp2 + x])
      else:
        qFace = weno5Right(q[ym1 + x], q[y0 + x], q[yp1 + x], q[yp2 + x], q[yp3 + x])
      fluxY[y0 + x] = vFace * qFace

  # Flux divergence -(dF/dx + dG/dy)
  for y in 0 ..< Grid2D:
    let y0 = y * Grid2D
    let ym1 = wrap2D(y - 1) * Grid2D
    for x in 0 ..< Grid2D:
      let xm1 = wrap2D(x - 1)
      let dfx = fluxX[y0 + x] - fluxX[y0 + xm1]
      let dfy = fluxY[y0 + x] - fluxY[ym1 + x]
      rhs[y0 + x] = -(dfx + dfy) * invDx
