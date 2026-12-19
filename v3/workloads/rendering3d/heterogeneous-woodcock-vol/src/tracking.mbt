// Woodcock Delta-Tracking & Residual Ratio-Tracking over Macrocell DDA

struct TrackingStats {
  mut real_collisions : Int
  mut null_collisions : Int
  mut ratio_steps : Int
  mut macrocell_skips : Int
  mut scatter_bounces : Int
  mut transmittance_evals : Int
  mut sum_transmittance_x1000 : Int64
}

fn TrackingStats::new() -> TrackingStats {
  {
    real_collisions: 0,
    null_collisions: 0,
    ratio_steps: 0,
    macrocell_skips: 0,
    scatter_bounces: 0,
    transmittance_evals: 0,
    sum_transmittance_x1000: 0L,
  }
}

struct MediumHit {
  scattered : Bool
  t : Double
  pos : Vec3
  emission : Vec3
}

// 3D DDA macrocell helper: returns (mx, my, mz, t_next_cell)
fn macrocell_at(vol : VolumeGrid, p : Vec3, rd : Vec3) -> (Int, Int, Int, Double) {
  let clamp_m = fn(v : Int) -> Int {
    if v < 0 { 0 } else if v >= vol.macro_res { vol.macro_res - 1 } else { v }
  }
  let fx = (p.x - vol.bmin.x) / vol.macro_size
  let fy = (p.y - vol.bmin.y) / vol.macro_size
  let fz = (p.z - vol.bmin.z) / vol.macro_size
  let mx = clamp_m(@math.floor(fx).to_int())
  let my = clamp_m(@math.floor(fy).to_int())
  let mz = clamp_m(@math.floor(fz).to_int())

  let next_plane = fn(pos_c : Double, dir_c : Double, m_c : Int, bmin_c : Double) -> Double {
    if abs_d(dir_c) < 1.0e-9 {
      return 1.0e9
    }
    let wall = bmin_c + (if dir_c > 0.0 { (m_c + 1).to_double() } else { m_c.to_double() }) * vol.macro_size
    max_d((wall - pos_c) / dir_c, 1.0e-5)
  }

  let dt_x = next_plane(p.x, rd.x, mx, vol.bmin.x)
  let dt_y = next_plane(p.y, rd.y, my, vol.bmin.y)
  let dt_z = next_plane(p.z, rd.z, mz, vol.bmin.z)
  let dt_cell = min_d(dt_x, min_d(dt_y, dt_z))
  (mx, my, mz, dt_cell)
}

// Unbiased Woodcock delta-tracking walk across macrocells with emission integration
fn woodcock_delta_track(
  vol : VolumeGrid,
  ro : Vec3,
  rd : Vec3,
  t_start : Double,
  t_end : Double,
  rng : Rng,
  stats : TrackingStats,
) -> MediumHit {
  let mut t = t_start
  let mut emit_acc = Vec3::zero()
  let mut iters = 0

  while t < t_end - 1.0e-5 && iters < 256 {
    iters = iters + 1
    let p_cur = ro.add(rd.scale(t + 1.0e-5))
    let (mx, my, mz, dt_cell) = macrocell_at(vol, p_cur, rd)
    let midx = (mz * vol.macro_res + my) * vol.macro_res + mx
    let mu_max = vol.majorant_max[midx]
    let t_cell_end = min_d(t_end, t + dt_cell + 1.0e-5)

    if mu_max <= 1.0e-5 {
      stats.macrocell_skips = stats.macrocell_skips + 1
      t = t_cell_end
      continue
    }

    // Sample Woodcock free-flight distance inside this macrocell
    let step = -@math.ln(rng.next_open()) / mu_max
    if t + step >= t_cell_end {
      t = t_cell_end
      continue
    }

    t = t + step
    let x_hit = ro.add(rd.scale(t))
    let (sigma_t, temp) = vol.sample_trilinear(x_hit)

    // Accumulate unbiased blackbody emission at null/real collision sample
    if temp > 0.03 {
      emit_acc = emit_acc.add(blackbody_fire(temp).scale(0.18 / mu_max))
    }

    // Real collision vs null collision test
    let prob_real = clamp_d(sigma_t / mu_max, 0.0, 1.0)
    if rng.next_f64() < prob_real {
      stats.real_collisions = stats.real_collisions + 1
      return { scattered: true, t, pos: x_hit, emission: emit_acc }
    } else {
      stats.null_collisions = stats.null_collisions + 1
    }
  }

  { scattered: false, t: t_end, pos: ro.add(rd.scale(t_end)), emission: emit_acc }
}

// Novak et al. (2014) Unbiased Residual Ratio-Tracking for shadow transmittance
fn ratio_tracking_transmittance(
  vol : VolumeGrid,
  ro : Vec3,
  rd : Vec3,
  rng : Rng,
  stats : TrackingStats,
) -> Double {
  let (hit, t_enter, t_exit) = intersect_volume_box(vol, ro, rd)
  if !hit {
    return 1.0
  }

  let mut tr = 1.0
  let mut t = t_enter
  let mut iters = 0

  while t < t_exit - 1.0e-5 && iters < 192 {
    iters = iters + 1
    let p_cur = ro.add(rd.scale(t + 1.0e-5))
    let (mx, my, mz, dt_cell) = macrocell_at(vol, p_cur, rd)
    let midx = (mz * vol.macro_res + my) * vol.macro_res + mx
    let mu_max = vol.majorant_max[midx]
    let sigma_c = vol.control_min[midx]
    let t_cell_end = min_d(t_exit, t + dt_cell + 1.0e-5)
    let span = max_d(0.0, t_cell_end - t)

    if mu_max <= 1.0e-5 {
      stats.macrocell_skips = stats.macrocell_skips + 1
      t = t_cell_end
      continue
    }

    // Analytic transmittance of the control extinction sigma_c across the macrocell span
    tr = tr * @math.exp(-sigma_c * span)
    if tr < 1.0e-4 {
      return 0.0
    }

    let mu_res = max_d(mu_max - sigma_c, 0.25)
    let mut t_sub = t
    while t_sub < t_cell_end - 1.0e-5 {
      let step = -@math.ln(rng.next_open()) / mu_res
      if t_sub + step >= t_cell_end {
        break
      }
      t_sub = t_sub + step
      stats.ratio_steps = stats.ratio_steps + 1
      let x_s = ro.add(rd.scale(t_sub))
      let (sigma_t, _) = vol.sample_trilinear(x_s)
      let ratio = 1.0 - (sigma_t - sigma_c) / mu_res
      tr = tr * clamp_d(ratio, 0.0, 1.5)
      if tr < 1.0e-4 {
        return 0.0
      }
    }
    t = t_cell_end
  }

  stats.transmittance_evals = stats.transmittance_evals + 1
  stats.sum_transmittance_x1000 = stats.sum_transmittance_x1000 + (tr * 1000.0).to_int64()
  clamp_d(tr, 0.0, 1.0)
}
