{.push checks: off.}

import weno5

# TVD 3rd-order SSP Runge-Kutta stepper (Shu & Osher 1988)

proc combine1D(dst, a, b, rhs: ptr Field1D; wa, wb, wdt: float64) =
  for i in 0 ..< N1D:
    dst[i] = wa * a[i] + wb * b[i] + wdt * rhs[i]

proc combine2D(dst, a, b, rhs: ptr Field2D; wa, wb, wdt: float64) =
  for i in 0 ..< N2D:
    dst[i] = wa * a[i] + wb * b[i] + wdt * rhs[i]

proc stepTVDRK3_1D*(u, u1, u2, rhs: ptr Field1D; dx, dt: float64) =
  # Stage 1: u1 = u + dt * L(u)
  rhsBurgers1D(u, rhs, dx)
  combine1D(u1, u, u, rhs, 1.0, 0.0, dt)

  # Stage 2: u2 = 0.75 * u + 0.25 * u1 + 0.25 * dt * L(u1)
  rhsBurgers1D(u1, rhs, dx)
  combine1D(u2, u, u1, rhs, 0.75, 0.25, 0.25 * dt)

  # Stage 3: u = (1/3) * u + (2/3) * u2 + (2/3) * dt * L(u2)
  rhsBurgers1D(u2, rhs, dx)
  combine1D(u, u, u2, rhs, 1.0 / 3.0, 2.0 / 3.0, (2.0 / 3.0) * dt)

proc stepTVDRK3_2D*(q, q1, q2, rhs, vx, vy: ptr Field2D; dx, dt: float64) =
  rhsAdvect2D(q, vx, vy, rhs, dx)
  combine2D(q1, q, q, rhs, 1.0, 0.0, dt)

  rhsAdvect2D(q1, vx, vy, rhs, dx)
  combine2D(q2, q, q1, rhs, 0.75, 0.25, 0.25 * dt)

  rhsAdvect2D(q2, vx, vy, rhs, dx)
  combine2D(q, q, q2, rhs, 1.0 / 3.0, 2.0 / 3.0, (2.0 / 3.0) * dt)
