// XPBD cloth integration + Unilateral Geodesic Long-Range Attachment (LRA) tether clamps

pub struct StepStats {
  max_tether_violation_pre : Double
  max_tether_violation_post : Double
  kinetic_energy : Double
  tether_clamps : Int
}

fn clamp01(x : Double) -> Double {
  if x < 0.0 {
    0.0
  } else if x > 1.0 {
    1.0
  } else {
    x
  }
}

fn resolve_capsule(p : Vec3, a : Vec3, b : Vec3, r : Double) -> Vec3 {
  let ab = b.sub(a)
  let ap = p.sub(a)
  let denom = ab.len_sq()
  let t = if denom > 1.0e-12 { clamp01(ap.dot(ab) / denom) } else { 0.0 }
  let closest = a.add(ab.scale(t))
  let diff = p.sub(closest)
  let d = diff.len()
  if d < r && d > 1.0e-12 {
    closest.add(diff.scale(r / d))
  } else if d <= 1.0e-12 {
    closest.add(Vec3::new(0.0, 0.0, -r))
  } else {
    p
  }
}

/// Executes one XPBD + Geodesic LRA tether step using a typed function-reference wind kernel.
pub fn step_lra_cloth(
  mesh : ClothMesh,
  dt : Double,
  time : Double,
  slack_ratio : Double,
  wind_fn : (Vec3, Double, Int) -> Vec3
) -> StepStats {
  let inv_dt2 = 1.0 / (dt * dt)

  // 1. External forces (gravity + aerodynamic wind callback) & prediction
  for i = 0; i < mesh.n; i = i + 1 {
    if mesh.pinned[i] {
      mesh.prev_pos[i] = mesh.pos[i]
      continue
    }
    mesh.prev_pos[i] = mesh.pos[i]
    let f_wind = wind_fn(mesh.pos[i], time, i)
    let accel = Vec3::new(f_wind.x, f_wind.y - 9.81, f_wind.z)
    let v_new = mesh.vel[i].add(accel.scale(dt))
    mesh.vel[i] = v_new
    mesh.pos[i] = mesh.pos[i].add(v_new.scale(dt))
  }

  // 2. Local XPBD distance & bending Gauss-Seidel relaxation (5 sweeps)
  let springs = mesh.springs
  let num_springs = springs.length()
  for _iter = 0; _iter < 5; _iter = _iter + 1 {
    for s_idx = 0; s_idx < num_springs; s_idx = s_idx + 1 {
      let sp = springs[s_idx]
      let w1 = mesh.inv_mass[sp.a]
      let w2 = mesh.inv_mass[sp.b]
      let w_sum = w1 + w2
      if w_sum <= 0.0 {
        continue
      }
      let delta = mesh.pos[sp.b].sub(mesh.pos[sp.a])
      let dist = delta.len()
      if dist <= 1.0e-12 {
        continue
      }
      let c = dist - sp.rest
      let alpha_tilde = sp.compliance * inv_dt2
      let lambda = -c / (w_sum + alpha_tilde)
      let corr = delta.scale(lambda / dist)
      if w1 > 0.0 {
        mesh.pos[sp.a] = mesh.pos[sp.a].sub(corr.scale(w1))
      }
      if w2 > 0.0 {
        mesh.pos[sp.b] = mesh.pos[sp.b].add(corr.scale(w2))
      }
    }
  }

  // Measure tether violation before unilateral LRA clamp
  let mut max_pre = 0.0
  for i = 0; i < mesh.topo_order.length(); i = i + 1 {
    let v = mesh.topo_order[i]
    let g = mesh.geo[v]
    let limit = g.geo_dist * (1.0 + slack_ratio)
    let d = mesh.pos[v].sub(mesh.pos[g.anchor]).len()
    let viol = d - limit
    if viol > max_pre {
      max_pre = viol
    }
  }

  // 3. Unilateral Geodesic Long-Range Attachment (LRA) tether clamps (in topological order)
  let mut clamps = 0
  for _pass = 0; _pass < 2; _pass = _pass + 1 {
    for i = 0; i < mesh.topo_order.length(); i = i + 1 {
      let v = mesh.topo_order[i]
      let g = mesh.geo[v]

      // Direct root geodesic tether clamp: ||x_v - x_anchor|| <= (1 + slack) * L_geo
      let anchor_pos = mesh.pos[g.anchor]
      let diff_a = mesh.pos[v].sub(anchor_pos)
      let dist_a = diff_a.len()
      let max_a = g.geo_dist * (1.0 + slack_ratio)
      if dist_a > max_a && dist_a > 1.0e-12 {
        mesh.pos[v] = anchor_pos.add(diff_a.scale(max_a / dist_a))
        clamps = clamps + 1
      }

      // Hierarchical parent geodesic edge tether clamp (preserves curved silhouettes)
      let p_idx = g.parent
      if p_idx >= 0 && p_idx != g.anchor {
        let p_pos = mesh.pos[p_idx]
        let diff_p = mesh.pos[v].sub(p_pos)
        let dist_p = diff_p.len()
        let max_p = g.parent_dist * (1.0 + slack_ratio * 1.5)
        if dist_p > max_p && dist_p > 1.0e-12 {
          mesh.pos[v] = p_pos.add(diff_p.scale(max_p / dist_p))
          clamps = clamps + 1
        }
      }
    }
  }

  // 4. Capsule collision + post-clamp tether violation + damped velocity update
  let mut max_post = 0.0
  let mut ke = 0.0
  let inv_dt = 1.0 / dt

  for i = 0; i < mesh.n; i = i + 1 {
    if mesh.pinned[i] {
      continue
    }
    if mesh.has_capsule {
      mesh.pos[i] = resolve_capsule(mesh.pos[i], mesh.cap_a, mesh.cap_b, mesh.cap_r)
    }
    let v_new = mesh.pos[i].sub(mesh.prev_pos[i]).scale(inv_dt * 0.992)
    mesh.vel[i] = v_new
    let mass = 1.0 / mesh.inv_mass[i]
    ke = ke + 0.5 * mass * v_new.len_sq()

    let g = mesh.geo[i]
    let limit = g.geo_dist * (1.0 + slack_ratio)
    let d = mesh.pos[i].sub(mesh.pos[g.anchor]).len()
    let viol = d - limit
    if viol > max_post {
      max_post = viol
    }
  }

  {
    max_tether_violation_pre: max_pre,
    max_tether_violation_post: max_post,
    kinetic_energy: ke,
    tether_clamps: clamps,
  }
}
