// ============================================================================
// RK4 Curved-Spacetime Null-Geodesic Integrator (Tail-Call + Multi-Value + Exn)
// ============================================================================

pub suberror GeodesicException {
  EventHorizonCaptured(Int)
  StepLimitExceeded(Int)
}

pub enum HitOutcome {
  CapturedHorizon
  HitDisk
  EscapedSky
}

pub struct PhotonTrace {
  outcome : HitOutcome
  hit_pos : Vec3
  exit_dir : Vec3
  steps : Int
  min_radius : Double
}

/// Evaluates one RK4 step on `(pos, vel)` returning `(next_pos, next_vel)`.
fn rk4_step(
  metric : BlackHoleMetric,
  pos : Vec3,
  vel : Vec3,
  h2 : Double,
  dt : Double,
) -> (Vec3, Vec3) {
  let k1_x = vel
  let k1_v = metric.geodesic_accel(pos, vel, h2)

  let p2 = pos.add(k1_x.scale(0.5 * dt))
  let v2 = vel.add(k1_v.scale(0.5 * dt))
  let k2_x = v2
  let k2_v = metric.geodesic_accel(p2, v2, h2)

  let p3 = pos.add(k2_x.scale(0.5 * dt))
  let v3 = vel.add(k2_v.scale(0.5 * dt))
  let k3_x = v3
  let k3_v = metric.geodesic_accel(p3, v3, h2)

  let p4 = pos.add(k3_x.scale(dt))
  let v4 = vel.add(k3_v.scale(dt))
  let k4_x = v4
  let k4_v = metric.geodesic_accel(p4, v4, h2)

  let inv6 = dt / 6.0
  let np = pos.add(
    k1_x.add(k2_x.scale(2.0)).add(k3_x.scale(2.0)).add(k4_x).scale(inv6),
  )
  let nv = vel
    .add(k1_v.add(k2_v.scale(2.0)).add(k3_v.scale(2.0)).add(k4_v).scale(inv6))
    .normalized()
  (np, nv)
}

/// Tail-recursive null-geodesic marcher returning multi-value tuple
/// `(HitOutcome, hit_pos, exit_dir, steps, min_r)` and raising GeodesicException
/// on horizon plunge or excessive photon-sphere orbiting.
fn march_geodesic_rec(
  metric : BlackHoleMetric,
  pos : Vec3,
  vel : Vec3,
  h2 : Double,
  step : Int,
  max_steps : Int,
  min_r : Double,
) -> (HitOutcome, Vec3, Vec3, Int, Double) raise GeodesicException {
  if step >= max_steps {
    raise StepLimitExceeded(step)
  }
  let r = pos.norm()
  let next_min_r = if r < min_r { r } else { min_r }
  if r <= metric.r_horizon {
    raise EventHorizonCaptured(step)
  }
  if r >= metric.r_escape && pos.dot(vel) > 0.0 {
    return (EscapedSky, pos, vel, step, next_min_r)
  }

  // Adaptive affine step size shrinks sharply near photon sphere (1.5 * r_s)
  let dt = clamp_d(0.065 * (r - 0.85 * metric.r_horizon), 0.035, 0.85)
  let (np, nv) = rk4_step(metric, pos, vel, h2, dt)

  // Check equatorial plane crossing (y = 0) for thin accretion disk intersection
  if (pos.y > 0.0 && np.y <= 0.0) || (pos.y < 0.0 && np.y >= 0.0) {
    let denom = abs_d(pos.y - np.y)
    let t = if denom > 1.0e-12 { abs_d(pos.y) / denom } else { 0.5 }
    let cross_p = pos.add(np.sub(pos).scale(t))
    let rc = (cross_p.x * cross_p.x + cross_p.z * cross_p.z).sqrt()
    if rc >= metric.disk_inner && rc <= metric.disk_outer {
      return (HitDisk, cross_p, nv, step + 1, next_min_r)
    }
  }

  march_geodesic_rec(metric, np, nv, h2, step + 1, max_steps, next_min_r)
}

pub fn integrate_photon(
  metric : BlackHoleMetric,
  origin : Vec3,
  dir : Vec3,
  max_steps : Int,
) -> PhotonTrace {
  let d = dir.normalized()
  let h_vec = origin.cross(d)
  let h2 = h_vec.norm_sq()
  try {
    let (outcome, hit_pos, exit_dir, steps, min_r) = march_geodesic_rec(
      metric,
      origin,
      d,
      h2,
      0,
      max_steps,
      origin.norm(),
    )
    { outcome, hit_pos, exit_dir, steps, min_radius: min_r }
  } catch {
    EventHorizonCaptured(s) =>
      {
        outcome: CapturedHorizon,
        hit_pos: Vec3::new(0.0, 0.0, 0.0),
        exit_dir: d,
        steps: s,
        min_radius: metric.r_horizon,
      }
    StepLimitExceeded(s) =>
      {
        outcome: CapturedHorizon,
        hit_pos: Vec3::new(0.0, 0.0, 0.0),
        exit_dir: d,
        steps: s,
        min_radius: metric.r_horizon * 1.5,
      }
  }
}
