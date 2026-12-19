/// Eulerian MAC grid projection, scalar transport, and WasmGC spatial parcel quadtree.

pub fn build_parcel_quadtree(
  items : Array[Parcel],
  cx : Double,
  cy : Double,
  half_size : Double,
  depth : Int,
) -> QuadNode {
  if items.length() <= 6 || depth >= 5 {
    return Leaf(items)
  }
  let q00 : Array[Parcel] = []
  let q10 : Array[Parcel] = []
  let q01 : Array[Parcel] = []
  let q11 : Array[Parcel] = []
  for i = 0; i < items.length(); i = i + 1 {
    let p = items[i]
    if p.x < cx {
      if p.y < cy {
        q00.push(p)
      } else {
        q01.push(p)
      }
    } else if p.y < cy {
      q10.push(p)
    } else {
      q11.push(p)
    }
  }
  let hs = half_size * 0.5
  Branch(
    build_parcel_quadtree(q00, cx - hs, cy - hs, hs, depth + 1),
    build_parcel_quadtree(q10, cx + hs, cy - hs, hs, depth + 1),
    build_parcel_quadtree(q01, cx - hs, cy + hs, hs, depth + 1),
    build_parcel_quadtree(q11, cx + hs, cy + hs, hs, depth + 1),
    cx,
    cy,
    half_size,
  )
}

/// Typed-function-reference fold over the WasmGC parcel quadtree
pub fn fold_quadtree(node : QuadNode, f : (Parcel) -> Double) -> Double {
  match node {
    Leaf(arr) => {
      let mut acc = 0.0
      for i = 0; i < arr.length(); i = i + 1 {
        acc = acc + f(arr[i])
      }
      acc
    }
    Branch(c00, c10, c01, c11, _, _, _) =>
      fold_quadtree(c00, f) +
      fold_quadtree(c10, f) +
      fold_quadtree(c01, f) +
      fold_quadtree(c11, f)
  }
}

pub fn clear_sources(g : MacGrid) -> Unit {
  let n = g.nx * g.ny
  for i = 0; i < n; i = i + 1 {
    g.src_fx[i] = 0.0
    g.src_fy[i] = 0.0
    g.src_mass[i] = 0.0
    g.src_heat[i] = 0.0
  }
}

fn sample_grid(g : MacGrid, field : Array[Double], gx : Double, gy : Double) -> Double {
  let cx = clamp_d(gx, 0.5, (g.nx - 2).to_double() + 0.499)
  let cy = clamp_d(gy, 0.5, (g.ny - 2).to_double() + 0.499)
  let x0 = cx.to_int()
  let y0 = cy.to_int()
  let x1 = x0 + 1
  let y1 = y0 + 1
  let sx = cx - x0.to_double()
  let sy = cy - y0.to_double()
  let c0 = field[g.idx(x0, y0)] + sx * (field[g.idx(x1, y0)] - field[g.idx(x0, y0)])
  let c1 = field[g.idx(x0, y1)] + sx * (field[g.idx(x1, y1)] - field[g.idx(x0, y1)])
  c0 + sy * (c1 - c0)
}

pub fn step_eulerian_gas(g : MacGrid, dt : Double) -> Unit {
  let nx = g.nx
  let ny = g.ny
  let inv_dx = 1.0 / g.dx

  // Apply crossflow inlet on left boundary + two-way spray momentum/heat/vapor sources
  for y = 1; y < ny - 1; y = y + 1 {
    let i_in = g.idx(0, y)
    let frac = y.to_double() / (ny - 1).to_double()
    g.u[i_in] = 1.8 * (4.0 * frac * (1.0 - frac) + 0.35)
    g.v[i_in] = 0.0
    g.t_gas[i_in] = 620.0
    g.y_vap[i_in] = 0.0
  }

  for y = 1; y < ny - 1; y = y + 1 {
    for x = 1; x < nx - 1; x = x + 1 {
      let id = g.idx(x, y)
      g.u[id] = clamp_d(g.u[id] + dt * g.src_fx[id], -35.0, 35.0)
      g.v[id] = clamp_d(g.v[id] + dt * g.src_fy[id], -35.0, 35.0)
      g.t_gas[id] = clamp_d(g.t_gas[id] + dt * g.src_heat[id], 295.0, 680.0)
      g.y_vap[id] = clamp_d(g.y_vap[id] + dt * g.src_mass[id], 0.0, 0.95)
    }
  }

  // Semi-Lagrangian advection + diffusion on gas velocity, temperature, and vapor fraction
  for y = 1; y < ny - 1; y = y + 1 {
    for x = 1; x < nx - 1; x = x + 1 {
      let id = g.idx(x, y)
      let bx = x.to_double() - dt * inv_dx * g.u[id]
      let by = y.to_double() - dt * inv_dx * g.v[id]
      let lap_u = g.u[g.idx(x - 1, y)] + g.u[g.idx(x + 1, y)] + g.u[g.idx(x, y - 1)] + g.u[g.idx(x, y + 1)] - 4.0 * g.u[id]
      let lap_v = g.v[g.idx(x - 1, y)] + g.v[g.idx(x + 1, y)] + g.v[g.idx(x, y - 1)] + g.v[g.idx(x, y + 1)] - 4.0 * g.v[id]
      g.u_tmp[id] = sample_grid(g, g.u, bx, by) + 0.02 * lap_u
      g.v_tmp[id] = sample_grid(g, g.v, bx, by) + 0.02 * lap_v
      g.t_tmp[id] = sample_grid(g, g.t_gas, bx, by)
      g.y_tmp[id] = sample_grid(g, g.y_vap, bx, by)
    }
  }

  for y = 1; y < ny - 1; y = y + 1 {
    for x = 1; x < nx - 1; x = x + 1 {
      let id = g.idx(x, y)
      g.u[id] = g.u_tmp[id]
      g.v[id] = g.v_tmp[id]
      g.t_gas[id] = g.t_tmp[id]
      g.y_vap[id] = g.y_tmp[id]
    }
  }

  // Divergence & Red-Black SOR pressure projection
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

  let omega = 1.45
  for iter = 0; iter < 14; iter = iter + 1 {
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

  // Outflow Neumann BC on right boundary
  for y = 1; y < ny - 1; y = y + 1 {
    let i_out = g.idx(nx - 1, y)
    let i_prev = g.idx(nx - 2, y)
    g.u[i_out] = g.u[i_prev]
    g.v[i_out] = g.v[i_prev]
    g.t_gas[i_out] = g.t_gas[i_prev]
    g.y_vap[i_out] = g.y_vap[i_prev]
  }
}
