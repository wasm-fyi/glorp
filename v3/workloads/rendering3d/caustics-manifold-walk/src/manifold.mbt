// Zeltner, Georgiev, Jakob (SIGGRAPH 2020) Specular Manifold Sampling (SMS)
// 2D Newton-Raphson solver over smooth dielectric/specular vertex chains

priv suberror ManifoldError {
  SingularJacobian
  OutOfDomain
  TotalInternalReflection
  InvalidHemisphere
  Diverged
  Occluded
}

struct ManifoldVertex {
  obj_id : Int
  surface : SurfaceKind
  is_refract : Bool
  eta_in : Double   // IOR on side of previous vertex x_{i-1}
  eta_out : Double  // IOR on side of next vertex x_{i+1}
  mut u : Double
  mut v : Double
  mut diff : SurfaceDiff
  mut frame : Frame
}

struct ManifoldStats {
  mut walks_attempted : Int
  mut walks_converged : Int
  mut one_bounce_hits : Int
  mut two_bounce_hits : Int
  mut newton_iters : Int
  mut errors_caught : Int
  mut unique_modes : Int
}

fn ManifoldStats::new() -> ManifoldStats {
  {
    walks_attempted: 0,
    walks_converged: 0,
    one_bounce_hits: 0,
    two_bounce_hits: 0,
    newton_iters: 0,
    errors_caught: 0,
    unique_modes: 0,
  }
}

fn ManifoldVertex::make(
  obj : SceneObject,
  is_refract : Bool,
  eta_in : Double,
  eta_out : Double,
  u : Double,
  v : Double,
) -> ManifoldVertex raise ManifoldError {
  match eval_surface_diff(obj.surface, u, v) {
    Some(d) => {
      let frame = Frame::from_normal_and_tangent(d.n, d.dp_du)
      {
        obj_id: obj.id,
        surface: obj.surface,
        is_refract,
        eta_in,
        eta_out,
        u: d.u,
        v: d.v,
        diff: d,
        frame,
      }
    }
    None => raise OutOfDomain
  }
}

fn ManifoldVertex::update(self : ManifoldVertex, u_new : Double, v_new : Double) -> Unit raise ManifoldError {
  match eval_surface_diff(self.surface, u_new, v_new) {
    Some(d) => {
      self.u = d.u
      self.v = d.v
      self.diff = d
      self.frame = Frame::from_normal_and_tangent(d.n, d.dp_du)
    }
    None => raise OutOfDomain
  }
}

// Project vector `vec` orthogonally to unit direction `w`: (I - w w^T) * vec
fn proj_perp(vec : Vec3, w : Vec3) -> Vec3 {
  vec.sub(w.scale(vec.dot(w)))
}

priv struct ConstraintBlock {
  c : Vec2     // 2D half-vector constraint (s·h_hat, t·h_hat)
  a : Mat2     // dC_i / d(u_{i-1}, v_{i-1})
  b : Mat2     // dC_i / d(u_i, v_i)
  d : Mat2     // dC_i / d(u_{i+1}, v_{i+1})
}

// Compute exact half-vector constraint C_i and 2x2 Jacobian blocks (A_i, B_i, D_i)
fn eval_vertex_constraint(
  v_prev_p : Vec3,
  v_prev_du : Vec3,
  v_prev_dv : Vec3,
  has_prev : Bool,
  vi : ManifoldVertex,
  v_next_p : Vec3,
  v_next_du : Vec3,
  v_next_dv : Vec3,
  has_next : Bool,
) -> ConstraintBlock raise ManifoldError {
  let d_in = v_prev_p.sub(vi.diff.p)
  let d_out = v_next_p.sub(vi.diff.p)
  let dist_i = d_in.norm()
  let dist_o = d_out.norm()
  if dist_i < 1.0e-7 || dist_o < 1.0e-7 {
    raise SingularJacobian
  }
  let inv_di = 1.0 / dist_i
  let inv_do = 1.0 / dist_o
  let wi = d_in.scale(inv_di)
  let wo = d_out.scale(inv_do)

  let ci = if vi.is_refract { vi.eta_in } else { 1.0 }
  let co = if vi.is_refract { vi.eta_out } else { 1.0 }

  let h_raw = wi.scale(ci).add(wo.scale(co))
  let hl = h_raw.norm()
  if hl < 1.0e-8 {
    raise SingularJacobian
  }
  let inv_hl = 1.0 / hl
  let h = h_raw.scale(inv_hl)

  let s = vi.frame.s
  let t = vi.frame.t
  let n = vi.frame.n

  let c_vec = Vec2::new(s.dot(h), t.dot(h))
  let h_dot_n = h.dot(n)

  // Helper: given d(h_raw)/dq, compute dh_hat/dq = (I - h h^T) * d(h_raw)/dq / ||h_raw||
  let dh_from_raw = fn(dr : Vec3) -> Vec3 {
    proj_perp(dr, h).scale(inv_hl)
  }

  // Block B_i = dC_i / d(u_i, v_i)
  let dwi_du = proj_perp(vi.diff.dp_du, wi).scale(-inv_di)
  let dwi_dv = proj_perp(vi.diff.dp_dv, wi).scale(-inv_di)
  let dwo_du = proj_perp(vi.diff.dp_du, wo).scale(-inv_do)
  let dwo_dv = proj_perp(vi.diff.dp_dv, wo).scale(-inv_do)

  let dh_du = dh_from_raw(dwi_du.scale(ci).add(dwo_du.scale(co)))
  let dh_dv = dh_from_raw(dwi_dv.scale(ci).add(dwo_dv.scale(co)))

  // Weingarten frame curvature terms: ds/du · h = -(s · dn/du) * (n · h), etc.
  let ds_du_h = -s.dot(vi.diff.dn_du) * h_dot_n
  let ds_dv_h = -s.dot(vi.diff.dn_dv) * h_dot_n
  let dt_du_h = -t.dot(vi.diff.dn_du) * h_dot_n
  let dt_dv_h = -t.dot(vi.diff.dn_dv) * h_dot_n

  let b_mat = Mat2::new(
    s.dot(dh_du) + ds_du_h,
    s.dot(dh_dv) + ds_dv_h,
    t.dot(dh_du) + dt_du_h,
    t.dot(dh_dv) + dt_dv_h,
  )

  // Block A_i = dC_i / d(u_{i-1}, v_{i-1})
  let a_mat = if has_prev {
    let dwi_pu = proj_perp(v_prev_du, wi).scale(inv_di)
    let dwi_pv = proj_perp(v_prev_dv, wi).scale(inv_di)
    let dh_pu = dh_from_raw(dwi_pu.scale(ci))
    let dh_pv = dh_from_raw(dwi_pv.scale(ci))
    Mat2::new(s.dot(dh_pu), s.dot(dh_pv), t.dot(dh_pu), t.dot(dh_pv))
  } else {
    Mat2::zero()
  }

  // Block D_i = dC_i / d(u_{i+1}, v_{i+1})
  let d_mat = if has_next {
    let dwo_nu = proj_perp(v_next_du, wo).scale(inv_do)
    let dwo_nv = proj_perp(v_next_dv, wo).scale(inv_do)
    let dh_nu = dh_from_raw(dwo_nu.scale(co))
    let dh_nv = dh_from_raw(dwo_nv.scale(co))
    Mat2::new(s.dot(dh_nu), s.dot(dh_nv), t.dot(dh_nu), t.dot(dh_nv))
  } else {
    Mat2::zero()
  }

  {
    c: c_vec,
    a: a_mat,
    b: b_mat,
    d: d_mat,
  }
}

// Block-tridiagonal 2x2 Thomas solver for J * dx = -C; returns (steps, |det(J)|)
fn solve_block_tridiagonal(blocks : Array[ConstraintBlock]) -> (Array[Vec2], Double) raise ManifoldError {
  let k = blocks.length()
  if k == 1 {
    let blk = blocks[0]
    let det = blk.b.det()
    match blk.b.inv() {
      Some(inv_b) => {
        let step = inv_b.mul_vec(Vec2::new(-blk.c.x, -blk.c.y))
        ([step], abs_d(det))
      }
      None => raise SingularJacobian
    }
  } else {
    // General k >= 2 block-tridiagonal forward elimination + back substitution
    let c_prime : Array[Mat2] = []
    let rhs_prime : Array[Vec2] = []
    let mut det_prod = 1.0

    for i = 0; i < k; i = i + 1 {
      let blk = blocks[i]
      let mut diag = blk.b
      let mut rhs = Vec2::new(-blk.c.x, -blk.c.y)
      if i > 0 {
        diag = diag.sub(blk.a.mul(c_prime[i - 1]))
        rhs = rhs.sub(blk.a.mul_vec(rhs_prime[i - 1]))
      }
      let d_i = diag.det()
      det_prod = det_prod * abs_d(d_i)
      match diag.inv() {
        Some(inv_diag) => {
          c_prime.push(inv_diag.mul(blk.d))
          rhs_prime.push(inv_diag.mul_vec(rhs))
        }
        None => raise SingularJacobian
      }
    }

    let steps : Array[Vec2] = Array::make(k, Vec2::new(0.0, 0.0))
    steps[k - 1] = rhs_prime[k - 1]
    for idx = k - 2; idx >= 0; idx = idx - 1 {
      let corr = c_prime[idx].mul_vec(steps[idx + 1])
      steps[idx] = rhs_prime[idx].sub(corr)
    }
    (steps, det_prod)
  }
}

struct WalkResult {
  throughput : Double
  solution_key : Int64
}

// Compute residual norm and blocks for an entire specular chain
fn eval_chain_blocks(
  x0 : Vec3,
  chain : Array[ManifoldVertex],
  x_light : Vec3,
) -> (Array[ConstraintBlock], Double) raise ManifoldError {
  let k = chain.length()
  let blocks : Array[ConstraintBlock] = []
  let mut err_sq = 0.0
  for i = 0; i < k; i = i + 1 {
    let has_prev = i > 0
    let has_next = i + 1 < k
    let prev_p = if has_prev { chain[i - 1].diff.p } else { x0 }
    let prev_du = if has_prev { chain[i - 1].diff.dp_du } else { Vec3::zero() }
    let prev_dv = if has_prev { chain[i - 1].diff.dp_dv } else { Vec3::zero() }
    let next_p = if has_next { chain[i + 1].diff.p } else { x_light }
    let next_du = if has_next { chain[i + 1].diff.dp_du } else { Vec3::zero() }
    let next_dv = if has_next { chain[i + 1].diff.dp_dv } else { Vec3::zero() }
    let blk = eval_vertex_constraint(
      prev_p, prev_du, prev_dv, has_prev,
      chain[i],
      next_p, next_du, next_dv, has_next,
    )
    err_sq = err_sq + blk.c.x * blk.c.x + blk.c.y * blk.c.y
    blocks.push(blk)
  }
  (blocks, err_sq.sqrt())
}

// Damped Newton-Raphson manifold walk converging specular chain to Fermat stationary path
fn newton_manifold_walk(
  scene : Scene,
  x0 : Vec3,
  n0 : Vec3,
  recv_obj_id : Int,
  chain : Array[ManifoldVertex],
  x_light : Vec3,
  stats : ManifoldStats,
) -> WalkResult raise ManifoldError {
  stats.walks_attempted = stats.walks_attempted + 1
  let k = chain.length()
  let max_iters = 14
  let tol = 1.0e-5
  let mut beta = 1.0
  let mut converged = false
  let mut final_det = 1.0

  for iter = 0; iter < max_iters; iter = iter + 1 {
    stats.newton_iters = stats.newton_iters + 1
    let (blocks, err) = eval_chain_blocks(x0, chain, x_light)
    if err < tol {
      // Compute final Jacobian determinant for generalized geometric term
      let (_, det_j) = solve_block_tridiagonal(blocks)
      final_det = det_j
      converged = true
      break
    }

    let (steps, _) = solve_block_tridiagonal(blocks)

    // Save current parameters for backtracking line search
    let saved_u : Array[Double] = []
    let saved_v : Array[Double] = []
    for i = 0; i < k; i = i + 1 {
      saved_u.push(chain[i].u)
      saved_v.push(chain[i].v)
    }

    // Clamp max parameter step magnitude to stay on local chart
    let mut max_step = 0.0
    for i = 0; i < k; i = i + 1 {
      let sn = steps[i].norm()
      if sn > max_step {
        max_step = sn
      }
    }
    let scale_cap = if max_step > 0.65 { 0.65 / max_step } else { 1.0 }

    let mut accepted = false
    for bt = 0; bt < 4; bt = bt + 1 {
      let step_s = beta * scale_cap
      let mut domain_ok = true
      for i = 0; i < k; i = i + 1 {
        let nu = saved_u[i] + steps[i].x * step_s
        let nv = saved_v[i] + steps[i].y * step_s
        try {
          chain[i].update(nu, nv)
        } catch {
          _ => {
            domain_ok = false
            break
          }
        }
      }
      if domain_ok {
        let try_err = try {
          let (_, e2) = eval_chain_blocks(x0, chain, x_light)
          e2
        } catch {
          _ => 1.0e9
        }
        if try_err < err * 1.02 || try_err < tol {
          accepted = true
          beta = min_d(1.0, beta * 1.35)
          break
        }
      }
      // Restore and halve step size
      for i = 0; i < k; i = i + 1 {
        chain[i].update(saved_u[i], saved_v[i])
      }
      beta = beta * 0.5
    }
    if !accepted {
      raise Diverged
    }
  }

  if !converged {
    raise Diverged
  }

  // Physical validity check: hemispheres, Fresnel transmittance/reflectance, and visibility!
  let mut fresnel_prod = 1.0
  let mut cos_x0 = 0.0
  for i = 0; i < k; i = i + 1 {
    let prev_p = if i == 0 { x0 } else { chain[i - 1].diff.p }
    let next_p = if i + 1 == k { x_light } else { chain[i + 1].diff.p }
    let wi = prev_p.sub(chain[i].diff.p).normalize()
    let wo = next_p.sub(chain[i].diff.p).normalize()
    let ci = wi.dot(chain[i].diff.n)
    let co = wo.dot(chain[i].diff.n)

    if i == 0 {
      cos_x0 = chain[0].diff.p.sub(x0).normalize().dot(n0)
      if cos_x0 <= 1.0e-4 {
        raise InvalidHemisphere
      }
    }

    if chain[i].is_refract {
      // Refraction requires wi and wo on opposite sides of the tangent plane
      if ci * co >= 0.0 {
        raise TotalInternalReflection
      }
      let f_r = fresnel_dielectric(abs_d(ci), chain[i].eta_in, chain[i].eta_out)
      let trans = 1.0 - f_r
      if trans <= 1.0e-5 {
        raise TotalInternalReflection
      }
      // Radiance compression factor (eta_i / eta_o)^2 accounted via transport
      fresnel_prod = fresnel_prod * trans
    } else {
      // Reflection requires wi and wo on the same front hemisphere
      if ci <= 1.0e-4 || co <= 1.0e-4 {
        raise InvalidHemisphere
      }
      // Conductor Fresnel (Schlick)
      let f0 = 0.88
      let om = 1.0 - clamp_d(ci, 0.0, 1.0)
      let f_c = f0 + (1.0 - f0) * om * om * om * om * om
      fresnel_prod = fresnel_prod * f_c
    }
  }

  // Visibility along all k + 1 segments of the caustic chain
  if !visible_between(scene, x0, chain[0].diff.p, recv_obj_id, chain[0].obj_id) {
    raise Occluded
  }
  for i = 0; i + 1 < k; i = i + 1 {
    if !visible_between(scene, chain[i].diff.p, chain[i + 1].diff.p, chain[i].obj_id, chain[i + 1].obj_id) {
      raise Occluded
    }
  }
  if !visible_between(scene, chain[k - 1].diff.p, x_light, chain[k - 1].obj_id, -1) {
    raise Occluded
  }

  // Generalized geometric throughput G = cos(theta_0) * prod(Fresnel) / (|det(dC/dx)| * dist_L^2)
  // Clamped safely to prevent singular caustic fireflies at exact fold cusps
  let d_last = x_light.sub(chain[k - 1].diff.p).norm_sq()
  let mut area_jac = 1.0
  for i = 0; i < k; i = i + 1 {
    let a = chain[i].diff.dp_du.cross(chain[i].diff.dp_dv).norm()
    area_jac = area_jac * max_d(a, 1.0e-4)
  }
  let denom = max_d(final_det, 0.04) * max_d(d_last, 0.25)
  let geom = min_d(8.0, cos_x0 * fresnel_prod * area_jac / denom)

  // Quantized spatial hash key for SMS multiplicity deduplication
  let mut key : Int64 = (chain[0].obj_id.to_int64() << 52)
  for i = 0; i < k; i = i + 1 {
    let qp = chain[i].diff.p
    let qx = (qp.x * 40.0 + 512.0).to_int().to_int64() & 0x3FFL
    let qy = (qp.y * 40.0 + 512.0).to_int().to_int64() & 0x3FFL
    let qz = (qp.z * 40.0 + 512.0).to_int().to_int64() & 0x3FFL
    let pack = (qx << 20) | (qy << 10) | qz
    key = key ^ (pack << (i * 17))
  }

  stats.walks_converged = stats.walks_converged + 1
  if k == 1 {
    stats.one_bounce_hits = stats.one_bounce_hits + 1
  } else {
    stats.two_bounce_hits = stats.two_bounce_hits + 1
  }

  { throughput: geom, solution_key: key }
}

// Run multi-seed Specular Manifold Sampling for a receiver point x0 across:
//   1) 2-bounce dispersive glass sphere caustic (enter + exit dielectric chain)
//   2) 1-bounce rippled water sheet refraction caustic
//   3) 1-bounce concave parabolic mirror reflection caustic
fn sample_sms_caustics(
  scene : Scene,
  x0 : Vec3,
  n0 : Vec3,
  recv_obj_id : Int,
  rng : Rng,
  trials_per_shape : Int,
  stats : ManifoldStats,
) -> Vec3 {
  let mut rad_r = 0.0
  let mut rad_g = 0.0
  let mut rad_b = 0.0
  let seen : @hashmap.HashMap[Int64, Int] = @hashmap.new()
  let light_r = scene.light.radius
  let sample_light_pt = fn() -> Vec3 {
    let u = rng.next_f64() * 2.0 - 1.0
    let phi = rng.next_f64() * 6.28318530718
    let r_xy = max_d(0.0, 1.0 - u * u).sqrt()
    scene.light.pos.add(Vec3::new(r_xy * @math.cos(phi), u, r_xy * @math.sin(phi)).scale(light_r))
  }
  let light_i = scene.light.intensity

  // 1. 2-bounce dispersive Glass Sphere caustic (RGB channels with Cauchy dispersion!)
  let glass_obj = scene.objects[scene.glass_id]
  let glass_etas = match glass_obj.material {
    Dielectric(er, eg, eb) => [er, eg, eb]
    _ => [1.51, 1.52, 1.54]
  }
  for ch = 0; ch < 3; ch = ch + 1 {
    let eta = glass_etas[ch]
    let mut ch_sum = 0.0
    let mut ch_hits = 0
    for tr = 0; tr < trials_per_shape; tr = tr + 1 {
      // Seed bottom hemisphere (exit vertex v0 facing floor) and top hemisphere (enter vertex v1 facing light)
      let u_exit = 2.05 + 0.85 * rng.next_f64()
      let v_exit = (rng.next_f64() * 2.0 - 1.0) * 3.14159265
      let u_enter = 0.25 + 0.95 * rng.next_f64()
      let v_enter = (rng.next_f64() * 2.0 - 1.0) * 3.14159265
      try {
        // Chain order: x0 (air) -> v0 (glass exit: air on x0 side, glass on v1 side)
        //            -> v1 (glass enter: glass on v0 side, air on light side) -> x_light
        let v0 = ManifoldVertex::make(glass_obj, true, 1.0, eta, u_exit, v_exit)
        let v1 = ManifoldVertex::make(glass_obj, true, eta, 1.0, u_enter, v_enter)
        let res = newton_manifold_walk(scene, x0, n0, recv_obj_id, [v0, v1], sample_light_pt(), stats)
        let ch_key = res.solution_key ^ (ch.to_int64() << 58)
        match seen.get(ch_key) {
          Some(cnt) => seen.set(ch_key, cnt + 1)
          None => {
            seen.set(ch_key, 1)
            stats.unique_modes = stats.unique_modes + 1
            ch_sum = ch_sum + res.throughput
            ch_hits = ch_hits + 1
          }
        }
      } catch {
        _ => stats.errors_caught = stats.errors_caught + 1
      }
    }
    if ch_hits > 0 {
      let contrib = ch_sum * 0.42
      if ch == 0 {
        rad_r = rad_r + contrib * light_i.x
      } else if ch == 1 {
        rad_g = rad_g + contrib * light_i.y
      } else {
        rad_b = rad_b + contrib * light_i.z
      }
    }
  }

  // 2. 1-bounce Rippled Water refraction caustic (dispersive RGB)
  let water_obj = scene.objects[scene.water_id]
  let water_etas = match water_obj.material {
    Dielectric(er, eg, eb) => [er, eg, eb]
    _ => [1.33, 1.333, 1.34]
  }
  for tr = 0; tr < trials_per_shape + 1; tr = tr + 1 {
    let su = (rng.next_f64() * 2.0 - 1.0) * 1.05
    let sv = (rng.next_f64() * 2.0 - 1.0) * 1.05
    try {
      // Floor is underwater (eta_in = water_eta), light is in air (eta_out = 1.0)
      let v0 = ManifoldVertex::make(water_obj, true, water_etas[1], 1.0, su, sv)
      let res = newton_manifold_walk(scene, x0, n0, recv_obj_id, [v0], sample_light_pt(), stats)
      match seen.get(res.solution_key) {
        Some(cnt) => seen.set(res.solution_key, cnt + 1)
        None => {
          seen.set(res.solution_key, 1)
          stats.unique_modes = stats.unique_modes + 1
          let w_tint = Vec3::new(0.74, 0.94, 1.05).scale(res.throughput * 0.28)
          rad_r = rad_r + w_tint.x * light_i.x
          rad_g = rad_g + w_tint.y * light_i.y
          rad_b = rad_b + w_tint.z * light_i.z
        }
      }
    } catch {
      _ => stats.errors_caught = stats.errors_caught + 1
    }
  }

  // 3. 1-bounce Concave Parabolic Mirror reflection caustic
  let mirror_obj = scene.objects[scene.mirror_id]
  let mirror_tint = match mirror_obj.material {
    Conductor(c) => c
    _ => Vec3::splat(0.95)
  }
  for tr = 0; tr < trials_per_shape; tr = tr + 1 {
    let ang = rng.next_f64() * 6.28318530718
    let rad = rng.next_f64().sqrt() * 0.96
    let su = rad * @math.cos(ang)
    let sv = rad * @math.sin(ang)
    try {
      let v0 = ManifoldVertex::make(mirror_obj, false, 1.0, 1.0, su, sv)
      let res = newton_manifold_walk(scene, x0, n0, recv_obj_id, [v0], sample_light_pt(), stats)
      match seen.get(res.solution_key) {
        Some(cnt) => seen.set(res.solution_key, cnt + 1)
        None => {
          seen.set(res.solution_key, 1)
          stats.unique_modes = stats.unique_modes + 1
          let contrib = res.throughput * 0.25
          rad_r = rad_r + mirror_tint.x * contrib * light_i.x
          rad_g = rad_g + mirror_tint.y * contrib * light_i.y
          rad_b = rad_b + mirror_tint.z * contrib * light_i.z
        }
      }
    } catch {
      _ => stats.errors_caught = stats.errors_caught + 1
    }
  }

  Vec3::new(rad_r, rad_g, rad_b)
}
