/// Occupancy-accelerated Instant-NGP volume raymarcher.

pub struct RenderStats {
  mut rays_marched : Int
  mut occ_skips : Int
  mut network_steps : Int
  mut early_terminations : Int
  mut exceptions_caught : Int
}

fn intersect_unit_box(orig : Vec3, dir : Vec3) -> (Double, Double) raise NerfError {
  if abs_d(dir.x) < 1.0e-9 && abs_d(dir.y) < 1.0e-9 && abs_d(dir.z) < 1.0e-9 {
    raise InvalidRay
  }
  let mut tmin = -1.0e30
  let mut tmax = 1.0e30

  let check_axis = fn(o : Double, d : Double) -> Unit {
    if abs_d(d) > 1.0e-8 {
      let inv = 1.0 / d
      let t1 = (-1.0 - o) * inv
      let t2 = (1.0 - o) * inv
      let ta = min_d(t1, t2)
      let tb = max_d(t1, t2)
      tmin = max_d(tmin, ta)
      tmax = min_d(tmax, tb)
    } else if o < -1.0 || o > 1.0 {
      tmin = 1.0
      tmax = 0.0
    }
  }
  check_axis(orig.x, dir.x)
  check_axis(orig.y, dir.y)
  check_axis(orig.z, dir.z)

  if tmax <= max_d(tmin, 0.0) {
    raise EmptyIntersection
  }
  (max_d(tmin, 0.0), tmax)
}

pub fn render_nerf_view(
  grid : HashGrid,
  mlp : NerfMlp,
  occ : OccupancyGrid,
  width : Int,
  height : Int,
  eye : Vec3,
  target : Vec3,
  buf : @buffer.Buffer,
  stats : RenderStats,
) -> Unit {
  let forward = target.sub(eye).norm()
  let right = forward.cross(Vec3::new(0.0, 1.0, 0.0)).norm()
  let up = right.cross(forward).norm()
  let aspect = width.to_double() / height.to_double()
  let fov_scale = 0.72

  let enc = Array::make(32, 0.0)
  let geo = Array::make(16, 0.0)
  let sh = Array::make(16, 0.0)

  for py = 0; py < height; py = py + 1 {
    let ndc_y = 1.0 - 2.0 * (py.to_double() + 0.5) / height.to_double()
    for px = 0; px < width; px = px + 1 {
      let ndc_x = (2.0 * (px.to_double() + 0.5) / width.to_double() - 1.0) * aspect
      let dir = forward
        .add(right.scale(ndc_x * fov_scale))
        .add(up.scale(ndc_y * fov_scale))
        .norm()

      let mut color = Vec3::new(0.04, 0.06, 0.11) // sky background
      let mut transmittance = 1.0

      try {
        let (t_start, t_end) = intersect_unit_box(eye, dir)
        stats.rays_marched = stats.rays_marched + 1
        encode_sh_dir(dir, sh)

        let mut accum = Vec3::zero()
        let mut t = t_start + 0.005
        let dt = 0.045
        while t < t_end {
          let p = eye.add(dir.scale(t))
          if !occ.is_occupied(p) {
            stats.occ_skips = stats.occ_skips + 1
            t = t + dt * 1.35
            continue
          }
          let p01 = Vec3::new((p.x + 1.0) * 0.5, (p.y + 1.0) * 0.5, (p.z + 1.0) * 0.5)
          grid.encode(p01, enc, true)
          let sigma = mlp.eval_density(enc, geo, true)
          stats.network_steps = stats.network_steps + 1

          if sigma > 0.08 {
            let rgb = mlp.eval_color(geo, sh, true)
            let alpha = 1.0 - exp_d(-sigma * dt)
            let weight = transmittance * alpha
            accum = accum.add(rgb.scale(weight))
            transmittance = transmittance * (1.0 - alpha)
            if transmittance < 0.01 {
              stats.early_terminations = stats.early_terminations + 1
              break
            }
          }
          t = t + dt
        }
        color = accum.add(color.scale(transmittance))
      } catch {
        _ => stats.exceptions_caught = stats.exceptions_caught + 1
      }

      let mapped = aces_tonemap(color)
      let r = clamp_d(mapped.x * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
      let g = clamp_d(mapped.y * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
      let b = clamp_d(mapped.z * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
      buf.write_byte(r)
      buf.write_byte(g)
      buf.write_byte(b)
    }
  }
}
