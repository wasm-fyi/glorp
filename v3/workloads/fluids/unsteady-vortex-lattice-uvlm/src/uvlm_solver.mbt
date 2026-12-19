///| Build local wing node coordinate with parabolic camber and swept taper
fn wing_local_point(cfg : WingConfig, ic : Int, ispan : Int) -> Vec3 {
  let u_c = ic.to_double() / cfg.nc.to_double()
  let v_s = (ispan.to_double() / cfg.ns.to_double()) - 0.5
  let y = v_s * cfg.span
  let abs_span = if v_s < 0.0 { -2.0 * v_s } else { 2.0 * v_s }
  let taper = 1.0 - 0.25 * abs_span
  let local_chord = cfg.chord * taper
  let sweep = 0.22 * cfg.chord * abs_span
  let x = sweep + (u_c - 0.25) * local_chord
  let z = 4.0 * cfg.camber * local_chord * u_c * (1.0 - u_c)
  Vec3::new(x, y, z)
}

///| Transform a local wing point into inertial coordinates at time t
fn transform_wing_point(
  cfg : WingConfig,
  p : Vec3,
  t : Double,
) -> (Vec3, Vec3) {
  let omega = 2.0 * cfg.reduced_freq * cfg.u_inf / cfg.chord
  let phase = omega * t
  let sin_p = @math.sin(phase)
  let cos_p = @math.cos(phase)

  let theta = cfg.pitch_amp * sin_p
  let theta_dot = cfg.pitch_amp * omega * cos_p
  let h = cfg.plunge_amp * cos_p
  let h_dot = -cfg.plunge_amp * omega * sin_p

  let abs_y = if p.y < 0.0 { -p.y } else { p.y }
  let flap_angle = cfg.flap_amp * sin_p
  let flap_dot = cfg.flap_amp * omega * cos_p

  let cos_t = @math.cos(theta)
  let sin_t = @math.sin(theta)
  let cos_f = @math.cos(flap_angle)
  let sin_f = @math.sin(flap_angle)

  // Apply pitch around y-axis, then spanwise flapping dihedral
  let xp = p.x * cos_t + p.z * sin_t
  let zp0 = -p.x * sin_t + p.z * cos_t

  let sign_y = if p.y >= 0.0 { 1.0 } else { -1.0 }
  let yp = sign_y * (abs_y * cos_f - zp0 * sin_f)
  let zp = abs_y * sin_f + zp0 * cos_f + h

  // Inertial point translated backward by freestream flight path or rotating rotor
  let pos = if cfg.is_rotor {
    let psi = omega * 0.5 * t
    let cp = @math.cos(psi)
    let sp = @math.sin(psi)
    let rx = xp * cp - yp * sp
    let ry = xp * sp + yp * cp
    Vec3::new(rx, ry, zp)
  } else {
    Vec3::new(xp - cfg.u_inf * t, yp, zp)
  }

  // Surface velocity due to kinematics + freestream
  let vx_kin = p.z * theta_dot * cos_t - p.x * theta_dot * sin_t
  let vz_pitch = -p.x * theta_dot * cos_t - p.z * theta_dot * sin_t
  let vy_flap = -sign_y * abs_y * flap_dot * sin_f
  let vz_flap = abs_y * flap_dot * cos_f + h_dot
  let vel = if cfg.is_rotor {
    let psi = omega * 0.5 * t
    let cp = @math.cos(psi)
    let sp = @math.sin(psi)
    let omega_r = omega * 0.5
    let rx = xp * cp - yp * sp
    let ry = xp * sp + yp * cp
    Vec3::new(
      vx_kin - omega_r * ry,
      vy_flap + omega_r * rx,
      vz_pitch + vz_flap - cfg.u_inf,
    )
  } else {
    Vec3::new(vx_kin - cfg.u_inf, vy_flap, vz_pitch + vz_flap)
  }
  (pos, vel)
}

///| Solve dense linear system A * x = b via Gaussian elimination with partial pivoting
fn solve_linear_system(a : Array[Double], b : Array[Double], n : Int) -> Array[Double] {
  let mat = a.copy()
  let rhs = b.copy()
  for k = 0; k < n; k = k + 1 {
    let mut piv = k
    let mut max_val = mat[k * n + k].abs()
    for i = k + 1; i < n; i = i + 1 {
      let v = mat[i * n + k].abs()
      if v > max_val {
        max_val = v
        piv = i
      }
    }
    if piv != k {
      for j = k; j < n; j = j + 1 {
        let tmp = mat[k * n + j]
        mat[k * n + j] = mat[piv * n + j]
        mat[piv * n + j] = tmp
      }
      let tr = rhs[k]
      rhs[k] = rhs[piv]
      rhs[piv] = tr
    }
    let diag = mat[k * n + k]
    let inv_d = if diag.abs() > 1.0e-12 { 1.0 / diag } else { 0.0 }
    for i = k + 1; i < n; i = i + 1 {
      let factor = mat[i * n + k] * inv_d
      if factor != 0.0 {
        for j = k + 1; j < n; j = j + 1 {
          mat[i * n + j] = mat[i * n + j] - factor * mat[k * n + j]
        }
        rhs[i] = rhs[i] - factor * rhs[k]
      }
    }
  }
  let x = Array::make(n, 0.0)
  for ii = 0; ii < n; ii = ii + 1 {
    let i = n - 1 - ii
    let mut sum = rhs[i]
    for j = i + 1; j < n; j = j + 1 {
      sum = sum - mat[i * n + j] * x[j]
    }
    let diag = mat[i * n + i]
    x[i] = if diag.abs() > 1.0e-12 { sum / diag } else { 0.0 }
  }
  x
}

///| Run full 3D UVLM time-stepping simulation
pub fn run_uvlm_simulation(
  cfg : WingConfig,
  n_steps : Int,
  dt : Double,
) -> (AeroMetrics, Array[Double], Array[WakeRow]) {
  let nc = cfg.nc
  let ns = cfg.ns
  let n_panels = nc * ns
  let rc_sq = 0.0025 * cfg.chord * cfg.chord
  let cutoff_sq = 36.0 * cfg.span * cfg.span

  // Preallocate bound vortex rings
  let bound : Array[VortexRing] = Array::makei(n_panels, fn(_i) {
    {
      p0: Vec3::zero(),
      p1: Vec3::zero(),
      p2: Vec3::zero(),
      p3: Vec3::zero(),
      colloc: Vec3::zero(),
      normal: Vec3::new(0.0, 0.0, 1.0),
      area: 0.0,
      gamma: 0.0,
      prev_gamma: 0.0,
    }
  })

  let wake_rows : Array[WakeRow] = []
  let prev_te : Array[Vec3] = Array::make(ns + 1, Vec3::zero())

  let mut cl_sum = 0.0
  let mut cd_sum = 0.0
  let mut cl_peak = -1.0e9
  let gamma_history : Array[Double] = []

  for step = 0; step < n_steps; step = step + 1 {
    let t = step.to_double() * dt

    // 1. Update wing node positions (shifted by 1/4 panel chord for vortex rings)
    let wing_nodes : Array[Array[Vec3]] = []
    let wing_vels : Array[Array[Vec3]] = []
    let dx_quarter = 0.25 / nc.to_double()
    for ic = 0; ic <= nc; ic = ic + 1 {
      let row_pos : Array[Vec3] = []
      let row_vel : Array[Vec3] = []
      for ispan = 0; ispan <= ns; ispan = ispan + 1 {
        let local_p = wing_local_point(cfg, ic, ispan)
        // Shift bound ring nodes back by 1/4 local panel chord
        let shifted = Vec3::new(local_p.x + dx_quarter * cfg.chord, local_p.y, local_p.z)
        let (pos, vel) = transform_wing_point(cfg, shifted, t)
        row_pos.push(pos)
        row_vel.push(vel)
      }
      wing_nodes.push(row_pos)
      wing_vels.push(row_vel)
    }

    // Current trailing-edge positions
    let curr_te : Array[Vec3] = Array::makei(ns + 1, fn(ispan) {
      wing_nodes[nc][ispan]
    })

    // 2. Update bound ring geometry, normals, collocation points, and kinematics RHS
    let colloc_vels : Array[Vec3] = Array::make(n_panels, Vec3::zero())
    for ic = 0; ic < nc; ic = ic + 1 {
      for ispan = 0; ispan < ns; ispan = ispan + 1 {
        let idx = ic * ns + ispan
        let r = bound[idx]
        r.prev_gamma = r.gamma
        r.p0 = wing_nodes[ic][ispan]
        r.p1 = wing_nodes[ic][ispan + 1]
        r.p2 = wing_nodes[ic + 1][ispan + 1]
        r.p3 = wing_nodes[ic + 1][ispan]
        // Collocation point at 3/4 panel chord (center of ring)
        let mid_le = r.p0.add(r.p1).scale(0.5)
        let mid_te = r.p3.add(r.p2).scale(0.5)
        r.colloc = mid_le.add(mid_te).scale(0.5)

        let diag_a = r.p2.sub(r.p0)
        let diag_b = r.p1.sub(r.p3)
        let cross_n = diag_b.cross(diag_a)
        let n_len = cross_n.norm()
        r.area = 0.5 * n_len
        r.normal = if n_len > 1.0e-12 {
          cross_n.scale(1.0 / n_len)
        } else {
          Vec3::new(0.0, 0.0, 1.0)
        }

        let v_avg = wing_vels[ic][ispan]
          .add(wing_vels[ic][ispan + 1])
          .add(wing_vels[ic + 1][ispan])
          .add(wing_vels[ic + 1][ispan + 1])
          .scale(0.25)
        colloc_vels[idx] = v_avg
      }
    }

    // 3. Shed new wake row from trailing edge (if step > 0)
    if step > 0 {
      let row_rings : Array[VortexRing] = []
      let row_nodes : Array[Vec3] = []
      for ispan = 0; ispan <= ns; ispan = ispan + 1 {
        row_nodes.push(prev_te[ispan])
      }
      for ispan = 0; ispan < ns; ispan = ispan + 1 {
        let te_gamma = bound[(nc - 1) * ns + ispan].gamma
        row_rings.push({
          p0: curr_te[ispan],
          p1: curr_te[ispan + 1],
          p2: prev_te[ispan + 1],
          p3: prev_te[ispan],
          colloc: Vec3::zero(),
          normal: Vec3::zero(),
          area: 0.0,
          gamma: te_gamma,
          prev_gamma: te_gamma,
        })
      }
      // Update existing leading wake row's upstream edge to curr_te
      if wake_rows.length() > 0 {
        let first_w = wake_rows[0]
        for ispan = 0; ispan < ns; ispan = ispan + 1 {
          first_w.rings[ispan].p0 = prev_te[ispan]
          first_w.rings[ispan].p1 = prev_te[ispan + 1]
        }
      }
      // Insert new shed row at front
      wake_rows.insert(0, { rings: row_rings, nodes: row_nodes })
    }

    for ispan = 0; ispan <= ns; ispan = ispan + 1 {
      prev_te[ispan] = curr_te[ispan]
    }

    // 4. Assemble AIC matrix A_ij and wake-induced RHS
    let aic = Array::make(n_panels * n_panels, 0.0)
    let rhs = Array::make(n_panels, 0.0)
    for i = 0; i < n_panels; i = i + 1 {
      let tgt = bound[i].colloc
      let nrm = bound[i].normal

      // Wake induced velocity at collocation point i
      let mut v_wake = Vec3::zero()
      for w = 0; w < wake_rows.length(); w = w + 1 {
        let wr = wake_rows[w]
        for j = 0; j < wr.rings.length(); j = j + 1 {
          let w_ring = wr.rings[j]
          let vind = ring_biot_savart(tgt, w_ring, rc_sq, cutoff_sq)
          v_wake = v_wake.add(vind.scale(w_ring.gamma))
        }
      }

      // Non-penetration boundary condition: (V_wake + V_bound - V_surface) . n = 0
      let v_rel = colloc_vels[i].sub(v_wake)
      rhs[i] = v_rel.dot(nrm)

      for j = 0; j < n_panels; j = j + 1 {
        let u_ij = ring_biot_savart(tgt, bound[j], rc_sq, cutoff_sq)
        aic[i * n_panels + j] = u_ij.dot(nrm)
      }
    }

    // 5. Solve A * Gamma = rhs
    let gammas = solve_linear_system(aic, rhs, n_panels)
    for i = 0; i < n_panels; i = i + 1 {
      bound[i].gamma = gammas[i]
      gamma_history.push(gammas[i])
    }

    // 6. Compute unsteady aerodynamic pressure jump and integrate Cl, Cd
    let mut total_force = Vec3::zero()
    let q_dyn = 0.5 * cfg.u_inf * cfg.u_inf * cfg.span * cfg.chord
    for ic = 0; ic < nc; ic = ic + 1 {
      for ispan = 0; ispan < ns; ispan = ispan + 1 {
        let idx = ic * ns + ispan
        let r = bound[idx]
        let dgamma_ic = if ic == 0 {
          r.gamma
        } else {
          r.gamma - bound[(ic - 1) * ns + ispan].gamma
        }
        let dgamma_is = if ispan == 0 {
          r.gamma
        } else {
          r.gamma - bound[ic * ns + (ispan - 1)].gamma
        }
        let dgamma_dt = (r.gamma - r.prev_gamma) / dt
        let span_vec = r.p1.sub(r.p0)
        let chord_vec = r.p3.sub(r.p0)
        let dc = chord_vec.norm() + 1.0e-9
        let ds = span_vec.norm() + 1.0e-9
        let v_loc = colloc_vels[idx].scale(-1.0)
        let dp = v_loc.dot(chord_vec) * (dgamma_ic / (dc * dc)) +
          v_loc.dot(span_vec) * (dgamma_is / (ds * ds)) +
          dgamma_dt
        total_force = total_force.add(r.normal.scale(dp * r.area))
      }
    }

    let cl = total_force.z / q_dyn
    let cd = total_force.x.abs() / q_dyn
    cl_sum = cl_sum + cl
    cd_sum = cd_sum + cd
    if cl > cl_peak {
      cl_peak = cl
    }

    // 7. Free-wake roll-up: convect wake nodes under self + bound vortex induction
    let n_wake = wake_rows.length()
    for w = 0; w < n_wake; w = w + 1 {
      let wr = wake_rows[w]
      let new_nodes : Array[Vec3] = Array::make(ns + 1, Vec3::zero())
      for k = 0; k <= ns; k = k + 1 {
        let node = wr.nodes[k]
        let mut vind = Vec3::zero()
        for j = 0; j < n_panels; j = j + 1 {
          vind = vind.add(ring_biot_savart(node, bound[j], rc_sq, cutoff_sq).scale(bound[j].gamma))
        }
        // Sample wake-on-wake induction for roll-up
        let w_end = if w + 6 < n_wake { w + 6 } else { n_wake }
        let w_start = if w >= 5 { w - 5 } else { 0 }
        for ww = w_start; ww < w_end; ww = ww + 1 {
          let wrow = wake_rows[ww]
          for jj = 0; jj < ns; jj = jj + 1 {
            let wring = wrow.rings[jj]
            vind = vind.add(ring_biot_savart(node, wring, rc_sq, cutoff_sq).scale(wring.gamma))
          }
        }
        new_nodes[k] = node.add(vind.scale(dt))
      }
      for k = 0; k <= ns; k = k + 1 {
        wr.nodes[k] = new_nodes[k]
      }
      // Sync adjacent wake ring vertices with updated nodes
      for ispan = 0; ispan < ns; ispan = ispan + 1 {
        wr.rings[ispan].p3 = wr.nodes[ispan]
        wr.rings[ispan].p2 = wr.nodes[ispan + 1]
        if w + 1 < n_wake {
          wake_rows[w + 1].rings[ispan].p0 = wr.nodes[ispan]
          wake_rows[w + 1].rings[ispan].p1 = wr.nodes[ispan + 1]
        }
      }
    }
  }

  let mut wake_z_min = 1.0e9
  let mut wake_z_max = -1.0e9
  let mut total_circ = 0.0
  for w = 0; w < wake_rows.length(); w = w + 1 {
    let wr = wake_rows[w]
    for k = 0; k < wr.nodes.length(); k = k + 1 {
      let z = wr.nodes[k].z
      if z < wake_z_min { wake_z_min = z }
      if z > wake_z_max { wake_z_max = z }
    }
    for j = 0; j < wr.rings.length(); j = j + 1 {
      total_circ = total_circ + wr.rings[j].gamma
    }
  }

  let metrics : AeroMetrics = {
    cl_mean: cl_sum / n_steps.to_double(),
    cd_mean: cd_sum / n_steps.to_double(),
    cl_peak,
    wake_height: if wake_z_max > wake_z_min { wake_z_max - wake_z_min } else { 0.0 },
    total_circ,
  }
  (metrics, gamma_history, wake_rows)
}
