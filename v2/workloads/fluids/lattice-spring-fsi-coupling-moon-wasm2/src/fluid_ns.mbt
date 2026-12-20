/// Incompressible Eulerian Navier-Stokes projection solver with pulsatile inflow.

fn sample_field(g : FluidGrid, f : Array[Double], gx : Double, gy : Double) -> Double {
  let cx = clamp_d(gx, 0.5, (g.nx - 2).to_double() + 0.499)
  let cy = clamp_d(gy, 0.5, (g.ny - 2).to_double() + 0.499)
  let x0 = cx.to_int()
  let y0 = cy.to_int()
  let x1 = x0 + 1
  let y1 = y0 + 1
  let sx = cx - x0.to_double()
  let sy = cy - y0.to_double()
  let c0 = f[g.idx(x0, y0)] + sx * (f[g.idx(x1, y0)] - f[g.idx(x0, y0)])
  let c1 = f[g.idx(x0, y1)] + sx * (f[g.idx(x1, y1)] - f[g.idx(x0, y1)])
  c0 + sy * (c1 - c0)
}

pub fn step_fluid_navier_stokes(g : FluidGrid, dt : Double, t : Double) -> Unit {
  let nx = g.nx
  let ny = g.ny
  let inv_h = 1.0 / g.h
  let nu = 0.0028

  // Pulsatile mitral inflow profile on x = 0, no-slip walls on y = 0 and y = ny - 1
  let pulse = 0.75 + 0.55 * @math.sin(2.0 * @math.PI * 3.5 * t)
  for y = 1; y < ny - 1; y = y + 1 {
    let frac = y.to_double() / (ny - 1).to_double()
    let parabolic = 6.0 * frac * (1.0 - frac)
    g.u[g.idx(0, y)] = pulse * parabolic
    g.v[g.idx(0, y)] = 0.0
  }
  for x = 0; x < nx; x = x + 1 {
    g.u[g.idx(x, 0)] = 0.0
    g.v[g.idx(x, 0)] = 0.0
    g.u[g.idx(x, ny - 1)] = 0.0
    g.v[g.idx(x, ny - 1)] = 0.0
  }

  // Semi-Lagrangian advection + viscous diffusion + IBM force body term
  let visc_c = nu * dt * inv_h * inv_h
  for y = 1; y < ny - 1; y = y + 1 {
    for x = 1; x < nx - 1; x = x + 1 {
      let id = g.idx(x, y)
      let bx = x.to_double() - dt * inv_h * g.u[id]
      let by = y.to_double() - dt * inv_h * g.v[id]
      let u_adv = sample_field(g, g.u, bx, by)
      let v_adv = sample_field(g, g.v, bx, by)
      let lap_u = g.u[g.idx(x - 1, y)] + g.u[g.idx(x + 1, y)] + g.u[g.idx(x, y - 1)] + g.u[g.idx(x, y + 1)] - 4.0 * g.u[id]
      let lap_v = g.v[g.idx(x - 1, y)] + g.v[g.idx(x + 1, y)] + g.v[g.idx(x, y - 1)] + g.v[g.idx(x, y + 1)] - 4.0 * g.v[id]
      g.u_tmp[id] = clamp_d(u_adv + visc_c * lap_u + dt * g.fx[id], -12.0, 12.0)
      g.v_tmp[id] = clamp_d(v_adv + visc_c * lap_v + dt * g.fy[id], -12.0, 12.0)
    }
  }

  for y = 1; y < ny - 1; y = y + 1 {
    for x = 1; x < nx - 1; x = x + 1 {
      let id = g.idx(x, y)
      g.u[id] = g.u_tmp[id]
      g.v[id] = g.v_tmp[id]
    }
  }

  // Divergence & Red-Black SOR pressure Poisson projection
  for y = 1; y < ny - 1; y = y + 1 {
    for x = 1; x < nx - 1; x = x + 1 {
      let id = g.idx(x, y)
      g.div[id] = -0.5 * (
        (g.u[g.idx(x + 1, y)] - g.u[g.idx(x - 1, y)]) +
        (g.v[g.idx(x, y + 1)] - g.v[g.idx(x, y - 1)])
      )
      g.p[id] = 0.0
    }
  }

  let omega = 1.48
  for iter = 0; iter < 16; iter = iter + 1 {
    for color = 0; color < 2; color = color + 1 {
      for y = 1; y < ny - 1; y = y + 1 {
        let xs = 1 + ((y + color) & 1)
        for x = xs; x < nx - 1; x = x + 2 {
          let id = g.idx(x, y)
          let nbr = g.p[g.idx(x - 1, y)] + g.p[g.idx(x + 1, y)] + g.p[g.idx(x, y - 1)] + g.p[g.idx(x, y + 1)]
          let target = 0.25 * (g.div[id] + nbr)
          g.p[id] = g.p[id] + omega * (target - g.p[id])
        }
      }
    }
  }

  for y = 1; y < ny - 1; y = y + 1 {
    for x = 1; x < nx - 1; x = x + 1 {
      let id = g.idx(x, y)
      g.u[id] = g.u[id] - 0.5 * (g.p[g.idx(x + 1, y)] - g.p[g.idx(x - 1, y)])
      g.v[id] = g.v[id] - 0.5 * (g.p[g.idx(x, y + 1)] - g.p[g.idx(x, y - 1)])
    }
  }

  for y = 1; y < ny - 1; y = y + 1 {
    g.u[g.idx(nx - 1, y)] = g.u[g.idx(nx - 2, y)]
    g.v[g.idx(nx - 1, y)] = g.v[g.idx(nx - 2, y)]
  }
}
