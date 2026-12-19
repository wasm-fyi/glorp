/// Peskin 4-point cosine regularized delta kernel for FSI spreading and interpolation.

pub fn peskin_phi(r : Double) -> Double {
  let ar = if r < 0.0 { -r } else { r }
  if ar >= 2.0 {
    0.0
  } else {
    0.25 * (1.0 + @math.cos(0.5 * @math.PI * ar))
  }
}

pub fn clear_fluid_forces(g : FluidGrid) -> Unit {
  let n = g.nx * g.ny
  for i = 0; i < n; i = i + 1 {
    g.fx[i] = 0.0
    g.fy[i] = 0.0
  }
}

/// Spread Lagrangian boundary forces onto surrounding 4x4 Eulerian fluid cells.
pub fn spread_forces(g : FluidGrid, body : ImmersedBody) -> Unit {
  let inv_h = 1.0 / g.h
  let inv_h2 = inv_h * inv_h
  let scale = body.ds * inv_h2
  for k = 0; k < body.nodes.length(); k = k + 1 {
    let nd = body.nodes[k]
    let gx = nd.x * inv_h
    let gy = nd.y * inv_h
    let ix0 = gx.floor().to_int() - 1
    let iy0 = gy.floor().to_int() - 1
    for dy_i = 0; dy_i < 4; dy_i = dy_i + 1 {
      let iy = iy0 + dy_i
      if iy <= 0 || iy >= g.ny - 1 {
        continue
      }
      let wy = peskin_phi(gy - iy.to_double())
      if wy == 0.0 {
        continue
      }
      for dx_i = 0; dx_i < 4; dx_i = dx_i + 1 {
        let ix = ix0 + dx_i
        if ix <= 0 || ix >= g.nx - 1 {
          continue
        }
        let wx = peskin_phi(gx - ix.to_double())
        let w = wx * wy * scale
        let id = g.idx(ix, iy)
        g.fx[id] = g.fx[id] + nd.fx * w
        g.fy[id] = g.fy[id] + nd.fy * w
      }
    }
  }
}

/// Interpolate Eulerian fluid velocity back to Lagrangian nodes and advect positions.
pub fn interpolate_and_advect(
  g : FluidGrid,
  body : ImmersedBody,
  dt : Double,
) -> Unit {
  let inv_h = 1.0 / g.h
  let min_x = g.h * 1.5
  let max_x = g.h * (g.nx - 2).to_double()
  let min_y = g.h * 1.5
  let max_y = g.h * (g.ny - 2).to_double()

  for k = 0; k < body.nodes.length(); k = k + 1 {
    let nd = body.nodes[k]
    if nd.pinned {
      nd.vx = 0.0
      nd.vy = 0.0
      continue
    }
    let gx = nd.x * inv_h
    let gy = nd.y * inv_h
    let ix0 = gx.floor().to_int() - 1
    let iy0 = gy.floor().to_int() - 1
    let mut ux = 0.0
    let mut vy = 0.0
    for dy_i = 0; dy_i < 4; dy_i = dy_i + 1 {
      let iy = iy0 + dy_i
      if iy < 0 || iy >= g.ny {
        continue
      }
      let wy = peskin_phi(gy - iy.to_double())
      if wy == 0.0 {
        continue
      }
      for dx_i = 0; dx_i < 4; dx_i = dx_i + 1 {
        let ix = ix0 + dx_i
        if ix < 0 || ix >= g.nx {
          continue
        }
        let wx = peskin_phi(gx - ix.to_double())
        let w = wx * wy
        let id = g.idx(ix, iy)
        ux = ux + g.u[id] * w
        vy = vy + g.v[id] * w
      }
    }
    nd.vx = ux
    nd.vy = vy
    nd.x = clamp_d(nd.x + ux * dt, min_x, max_x)
    nd.y = clamp_d(nd.y + vy * dt, min_y, max_y)
  }
}
