/// Schiller-Naumann drag, Ranz-Marshall convective evaporation, and TAB droplet breakup.

pub struct SprayStats {
  mut evaporated_count : Int
  mut breakup_count : Int
  mut total_vapor_mass : Double
}

fn sample_bilinear(grid : MacGrid, field : Array[Double], px : Double, py : Double) -> Double {
  let gx = clamp_d(px / grid.dx, 0.5, (grid.nx - 2).to_double() + 0.499)
  let gy = clamp_d(py / grid.dx, 0.5, (grid.ny - 2).to_double() + 0.499)
  let x0 = gx.to_int()
  let y0 = gy.to_int()
  let x1 = x0 + 1
  let y1 = y0 + 1
  let sx = gx - x0.to_double()
  let sy = gy - y0.to_double()
  let c00 = field[grid.idx(x0, y0)]
  let c10 = field[grid.idx(x1, y0)]
  let c01 = field[grid.idx(x0, y1)]
  let c11 = field[grid.idx(x1, y1)]
  let c0 = c00 + sx * (c10 - c00)
  let c1 = c01 + sx * (c11 - c01)
  c0 + sy * (c1 - c0)
}

fn deposit_bilinear(grid : MacGrid, field : Array[Double], px : Double, py : Double, val : Double) -> Unit {
  let gx = clamp_d(px / grid.dx, 0.5, (grid.nx - 2).to_double() + 0.499)
  let gy = clamp_d(py / grid.dx, 0.5, (grid.ny - 2).to_double() + 0.499)
  let x0 = gx.to_int()
  let y0 = gy.to_int()
  let x1 = x0 + 1
  let y1 = y0 + 1
  let sx = gx - x0.to_double()
  let sy = gy - y0.to_double()
  let w00 = (1.0 - sx) * (1.0 - sy)
  let w10 = sx * (1.0 - sy)
  let w01 = (1.0 - sx) * sy
  let w11 = sx * sy
  let i00 = grid.idx(x0, y0)
  let i10 = grid.idx(x1, y0)
  let i01 = grid.idx(x0, y1)
  let i11 = grid.idx(x1, y1)
  field[i00] = field[i00] + w00 * val
  field[i10] = field[i10] + w10 * val
  field[i01] = field[i01] + w01 * val
  field[i11] = field[i11] + w11 * val
}

pub fn inject_spray_nozzle(
  parcels : @deque.Deque[Parcel],
  rng : @random.Rand,
  next_id : Ref[Int],
  step_idx : Int,
  grid : MacGrid,
) -> Unit {
  let cx = (grid.nx.to_double() * 0.5) * grid.dx
  let cy = (grid.ny.to_double() - 3.5) * grid.dx
  let rho_l = 780.0
  let count = 14
  for i = 0; i < count; i = i + 1 {
    let angle = -0.5 * @math.PI + (rng.double() - 0.5) * 0.58
    let speed = 18.0 + rng.double() * 8.0 + 0.2 * (step_idx % 4).to_double()
    let d0 = 0.00018 + rng.double() * 0.00016 // 180-340 microns
    let vol_one = (@math.PI / 6.0) * d0 * d0 * d0
    let num_drops = 240.0
    let id = next_id.val
    next_id.val = id + 1
    let p : Parcel = {
      id,
      x: cx + (rng.double() - 0.5) * 0.004,
      y: cy + (rng.double() - 0.5) * 0.002,
      u: speed * @math.cos(angle),
      v: speed * @math.sin(angle),
      diam: d0,
      temp: 305.0,
      mass: rho_l * vol_one * num_drops,
      num_drops,
      tab_y: 0.02,
      tab_ydot: 0.0,
      active: true,
    }
    parcels.push_back(p)
  }
}

fn integrate_single_parcel(
  p : Parcel,
  grid : MacGrid,
  dt : Double,
  stats : SprayStats,
) -> Unit raise SprayError {
  if !p.active {
    return
  }
  let rho_g = 1.15
  let mu_g = 2.4e-5
  let rho_l = 780.0
  let mu_l = 0.0018
  let sigma = 0.024
  let cp_l = 2100.0
  let l_vap = 320000.0
  let k_g = 0.044
  let d_vap = 2.8e-5
  let pr_third = 0.89 // Pr^(1/3)
  let sc_third = 0.92 // Sc^(1/3)
  let cell_vol = grid.dx * grid.dx * grid.dx

  let ug = sample_bilinear(grid, grid.u, p.x, p.y)
  let vg = sample_bilinear(grid, grid.v, p.x, p.y)
  let tg = sample_bilinear(grid, grid.t_gas, p.x, p.y)
  let yv = sample_bilinear(grid, grid.y_vap, p.x, p.y)

  let rx = ug - p.u
  let ry = vg - p.v
  let rel_spd = (rx * rx + ry * ry).sqrt()
  let d = p.diam
  let re_p = rho_g * rel_spd * d / mu_g

  // Schiller-Naumann drag coefficient
  let cd = if re_p < 1.0e-4 {
    240000.0
  } else if re_p < 1000.0 {
    (24.0 / re_p) * (1.0 + 0.15 * @math.pow(re_p, 0.687))
  } else {
    0.44
  }

  let tau_p_inv = if d > 1.0e-6 {
    (0.75 * rho_g * cd * rel_spd) / (rho_l * d)
  } else {
    0.0
  }

  // Semi-implicit velocity update for stiff small droplets
  let factor = 1.0 / (1.0 + dt * tau_p_inv)
  let u_new = (p.u + dt * (tau_p_inv * ug)) * factor
  let v_new = (p.v + dt * (tau_p_inv * vg - 9.81)) * factor

  // Two-way momentum coupling force back onto Eulerian gas
  let dvx = (u_new - p.u) * p.mass / (dt * rho_g * cell_vol)
  let dvy = (v_new - p.v) * p.mass / (dt * rho_g * cell_vol)
  deposit_bilinear(grid, grid.src_fx, p.x, p.y, -dvx)
  deposit_bilinear(grid, grid.src_fy, p.x, p.y, -dvy)

  p.u = u_new
  p.v = v_new
  p.x = p.x + p.u * dt
  p.y = p.y + p.v * dt

  // Ranz-Marshall convective evaporation & heating
  let re_sqrt = re_p.sqrt()
  let nu = 2.0 + 0.6 * re_sqrt * pr_third
  let sh = 2.0 + 0.6 * re_sqrt * sc_third
  let t_boil = 440.0
  let y_surf = clamp_d(0.38 * @math.exp(5.2 * (1.0 - t_boil / clamp_d(p.temp, 280.0, 460.0))), 0.01, 0.92)
  let b_m = clamp_d((y_surf - yv) / clamp_d(1.0 - y_surf, 0.08, 1.0), 0.0, 2.5)
  let area_one = @math.PI * d * d
  let m_dot_one = if d > 1.0e-6 {
    @math.PI * d * rho_g * d_vap * sh * @math.ln(1.0 + b_m)
  } else {
    0.0
  }
  let dm_total = clamp_d(m_dot_one * p.num_drops * dt, 0.0, p.mass * 0.85)
  p.mass = p.mass - dm_total
  stats.total_vapor_mass = stats.total_vapor_mass + dm_total
  deposit_bilinear(grid, grid.src_mass, p.x, p.y, dm_total / (dt * rho_g * cell_vol))

  let h_conv = k_g * nu / (if d > 1.0e-6 { d } else { 1.0e-6 })
  let q_conv = h_conv * area_one * (tg - p.temp) * p.num_drops
  let q_net = q_conv - m_dot_one * p.num_drops * l_vap
  if p.mass > 1.0e-12 {
    p.temp = clamp_d(p.temp + (q_net * dt) / (p.mass * cp_l), 280.0, 455.0)
    let vol_one = p.mass / (rho_l * p.num_drops)
    p.diam = @math.cbrt((6.0 * vol_one) / @math.PI)
  } else {
    p.diam = 0.0
  }
  deposit_bilinear(grid, grid.src_heat, p.x, p.y, -q_conv / (rho_g * 1005.0 * cell_vol))

  if p.diam < 0.000018 || p.mass < 1.0e-10 {
    raise ParcelEvaporated(p.id)
  }

  // Boundary exit check
  let max_x = (grid.nx - 2).to_double() * grid.dx
  let max_y = (grid.ny - 2).to_double() * grid.dx
  if p.x < grid.dx || p.x > max_x || p.y < grid.dx || p.y > max_y {
    p.active = false
    return
  }

  // Taylor Analogy Breakup (TAB) Weber-driven oscillation
  let r = 0.5 * p.diam
  let we = rho_g * rel_spd * rel_spd * r / sigma
  if we > 2.2 {
    let omega2 = (8.0 * sigma) / (rho_l * r * r * r)
    let damp = (5.0 * mu_l) / (rho_l * r * r)
    let force = (0.6666667 * rho_g * rel_spd * rel_spd) / (rho_l * r * r)
    // Sub-stepped TAB oscillator
    let sub_dt = dt * 0.25
    for k = 0; k < 4; k = k + 1 {
      let ydd = force - omega2 * p.tab_y - damp * p.tab_ydot
      p.tab_ydot = clamp_d(p.tab_ydot + ydd * sub_dt, -4000.0, 4000.0)
      p.tab_y = clamp_d(p.tab_y + p.tab_ydot * sub_dt, -1.5, 2.0)
    }
    if p.tab_y >= 1.0 {
      let r_child = r / (1.0 + 0.12 * we.sqrt())
      let child_d = clamp_d(2.0 * r_child, 0.000022, p.diam * 0.82)
      raise ShatterBreakup(p.id, child_d)
    }
  }
}

pub fn step_lagrangian_parcels(
  parcels : @deque.Deque[Parcel],
  grid : MacGrid,
  dt : Double,
  next_id : Ref[Int],
  stats : SprayStats,
) -> Unit {
  let n = parcels.length()
  let spawned : Array[Parcel] = []
  for i = 0; i < n; i = i + 1 {
    let p = parcels[i]
    if !p.active {
      continue
    }
    try {
      integrate_single_parcel(p, grid, dt, stats)
    } catch {
      ParcelEvaporated(_) => {
        p.active = false
        stats.evaporated_count = stats.evaporated_count + 1
      }
      ShatterBreakup(_, child_d) => {
        stats.breakup_count = stats.breakup_count + 1
        // Split parent mass evenly into parent + child droplet parcel
        let half_mass = p.mass * 0.5
        let ratio = (p.diam / child_d)
        let child_drops = p.num_drops * 0.5 * ratio * ratio * ratio
        p.mass = half_mass
        p.diam = child_d
        p.num_drops = child_drops
        p.tab_y = 0.0
        p.tab_ydot = 0.0

        let cid = next_id.val
        next_id.val = cid + 1
        let child : Parcel = {
          id: cid,
          x: p.x + 0.0008,
          y: p.y - 0.0005,
          u: p.u * 0.96 + 0.45,
          v: p.v * 0.96 - 0.25,
          diam: child_d,
          temp: p.temp,
          mass: half_mass,
          num_drops: child_drops,
          tab_y: 0.0,
          tab_ydot: 0.0,
          active: true,
        }
        spawned.push(child)
      }
    }
  }
  for j = 0; j < spawned.length(); j = j + 1 {
    parcels.push_back(spawned[j])
  }
  // Prune inactive parcels from the front when queue grows large
  while parcels.length() > 0 && !parcels.front().unwrap().active {
    ignore(parcels.pop_front())
  }
}
