{.push checks: off.}

import weno5
import rk3

const Pi = 3.14159265358979323846

var
  u1D, u1D_1, u1D_2, rhs1D: Field1D
  q2D, q2D_1, q2D_2, rhs2D, vx2D, vy2D: Field2D

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc f64Bits(x: float64): uint64 {.inline.} =
  cast[uint64](x)

proc initBurgers1D(dx: float64) =
  for i in 0 ..< N1D:
    let x = (float64(i) + 0.5) * dx
    # Smooth compound wave that steepens into sharp N-wave shock + rarefaction
    u1D[i] = 0.5 + 1.0 * c_sin(2.0 * Pi * x) + 0.35 * c_cos(4.0 * Pi * x)

proc initZalesakAndVortex2D(dx: float64) =
  for y in 0 ..< Grid2D:
    let py = (float64(y) + 0.5) * dx - 0.5
    for x in 0 ..< Grid2D:
      let px = (float64(x) + 0.5) * dx - 0.5
      let id = y * Grid2D + x

      # Rigid rotation + gentle deformational shear
      vx2D[id] = -2.0 * Pi * py + 0.25 * c_sin(2.0 * Pi * (px + 0.5)) * c_cos(2.0 * Pi * (py + 0.5))
      vy2D[id] =  2.0 * Pi * px - 0.25 * c_cos(2.0 * Pi * (px + 0.5)) * c_sin(2.0 * Pi * (py + 0.5))

      # Slotted cylinder (Zalesak disk) centered at (0.0, 0.22)
      let dxDisk = px
      let dyDisk = py - 0.22
      let rDisk = c_sqrt(dxDisk * dxDisk + dyDisk * dyDisk)
      var val = 0.0
      if rDisk <= 0.16:
        if not (c_fabs(dxDisk) < 0.032 and py < 0.26):
          val = 1.0

      # Smooth Gaussian bell centered at (0.0, -0.22)
      let dxCone = px
      let dyCone = py + 0.22
      let r2Cone = dxCone * dxCone + dyCone * dyCone
      val += 0.9 * c_exp(-r2Cone / 0.009)
      q2D[id] = val

proc benchmark*(): uint64 {.exportc.} =
  zeroMem(addr u1D, sizeof(u1D))
  zeroMem(addr q2D, sizeof(q2D))

  var h = 14695981039346656037'u64

  # Part 1: 1D nonlinear Burgers shock formation (256 cells, 120 TVD-RK3 steps)
  let dx1 = 1.0 / float64(N1D)
  let dt1 = 0.35 * dx1 / 1.85
  initBurgers1D(dx1)
  for step in 0 ..< 120:
    stepTVDRK3_1D(addr u1D, addr u1D_1, addr u1D_2, addr rhs1D, dx1, dt1)
    if step mod 30 == 29:
      var tv = 0.0
      for i in 0 ..< N1D:
        let ip1 = (i + 1) and (N1D - 1)
        tv += c_fabs(u1D[ip1] - u1D[i])
      h = fnv1a64(h, f64Bits(tv))

  for i in 0 ..< N1D:
    h = fnv1a64(h, f64Bits(u1D[i]))

  # Part 2: 2D Zalesak slotted disk + Gaussian bell advection (64x64, 36 TVD-RK3 steps)
  let dx2 = 1.0 / float64(Grid2D)
  let dt2 = 0.25 * dx2 / 3.4
  initZalesakAndVortex2D(dx2)
  for step in 0 ..< 36:
    stepTVDRK3_2D(addr q2D, addr q2D_1, addr q2D_2, addr rhs2D, addr vx2D, addr vy2D, dx2, dt2)
    if step mod 9 == 8:
      var mass = 0.0
      var l2 = 0.0
      for i in 0 ..< N2D:
        let v = q2D[i]
        mass += v
        l2 += v * v
      h = fnv1a64(h, f64Bits(mass))
      h = fnv1a64(h, f64Bits(l2))

  for i in countup(0, N2D - 1, 5):
    h = fnv1a64(h, f64Bits(q2D[i]))

  return h
