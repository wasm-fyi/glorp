// Volumetric Path Tracer Rendering Smoke, Clouds & Fire with Woodcock & Ratio Tracking

struct VolumeRenderOutput {
  rgba : @buffer.Buffer
  vol : VolumeGrid
  stats : TrackingStats
}

fn sample_studio_sky(dir : Vec3, sun_dir : Vec3, sun_rad : Vec3) -> Vec3 {
  let t = clamp_d(dir.y * 0.5 + 0.5, 0.0, 1.0)
  let base = Vec3::new(0.08, 0.11, 0.16).scale(1.0 - t).add(Vec3::new(0.24, 0.36, 0.58).scale(t))
  let sc = max_d(0.0, dir.dot(sun_dir))
  base.add(sun_rad.scale(@math.pow(sc, 28.0) * 0.35))
}

fn trace_volume_path(
  vol : VolumeGrid,
  ro_in : Vec3,
  rd_in : Vec3,
  sun_dir : Vec3,
  sun_rad : Vec3,
  rng : Rng,
  stats : TrackingStats,
) -> Vec3 {
  let mut ro = ro_in
  let mut rd = rd_in
  let mut beta = Vec3::splat(1.0)
  let mut accum = Vec3::zero()

  for bounce = 0; bounce < 5; bounce = bounce + 1 {
    let (hit_box, t_enter, t_exit) = intersect_volume_box(vol, ro, rd)
    if !hit_box {
      accum = accum.add(beta.mul(sample_studio_sky(rd, sun_dir, sun_rad)))
      break
    }

    let mhit = woodcock_delta_track(vol, ro, rd, t_enter, t_exit, rng, stats)
    accum = accum.add(beta.mul(mhit.emission))

    if !mhit.scattered {
      // Escaped volume box -> check studio floor y = -1.25 or sky
      if rd.y < -1.0e-3 {
        let tg = (-1.25 - ro.y) / rd.y
        if tg > 0.0 {
          let gp = ro.add(rd.scale(tg))
          let checker = if (@math.floor(gp.x * 1.5) + @math.floor(gp.z * 1.5)).to_int() % 2 == 0 {
            0.26
          } else {
            0.14
          }
          let tr_sun = ratio_tracking_transmittance(vol, gp, sun_dir, rng, stats)
          let ndl = max_d(0.0, sun_dir.y)
          let floor_col = Vec3::splat(checker).scale(0.25 + 0.75 * ndl * tr_sun)
          accum = accum.add(beta.mul(floor_col))
          break
        }
      }
      accum = accum.add(beta.mul(sample_studio_sky(rd, sun_dir, sun_rad)))
      break
    }

    // Real scattering event: Next-Event Estimation toward sun via residual ratio tracking
    stats.scatter_bounces = stats.scatter_bounces + 1
    let tr_sun = ratio_tracking_transmittance(vol, mhit.pos, sun_dir, rng, stats)
    let phase = eval_hg(rd.dot(sun_dir), vol.hg_g)
    accum = accum.add(beta.mul(vol.albedo).mul(sun_rad).scale(tr_sun * phase))

    // Scatter into new direction sampled from Henyey-Greenstein phase function
    beta = beta.mul(vol.albedo)
    rd = sample_hg(rd, vol.hg_g, rng.next_f64(), rng.next_f64())
    ro = mhit.pos.add(rd.scale(1.0e-3))

    // Russian roulette after bounce 2
    if bounce >= 2 {
      let q = clamp_d(max_d(beta.x, max_d(beta.y, beta.z)), 0.1, 0.95)
      if rng.next_f64() > q {
        break
      }
      beta = beta.scale(1.0 / q)
    }
  }

  accum
}

fn render_woodcock_volume(width : Int, height : Int) -> VolumeRenderOutput {
  let vol = build_smoke_fire_volume()
  let stats = TrackingStats::new()
  let rng = Rng::new(0xC00DC0C4F12E7711UL)

  let sun_dir = Vec3::new(0.58, 0.68, 0.45).normalize()
  let sun_rad = Vec3::new(5.6, 5.1, 4.4)

  let cam_pos = Vec3::new(0.35, 0.35, 3.65)
  let cam_target = Vec3::new(0.0, 0.0, 0.0)
  let fwd = cam_target.sub(cam_pos).normalize()
  let right = fwd.cross(Vec3::new(0.0, 1.0, 0.0)).normalize()
  let up = right.cross(fwd).normalize()
  let aspect = width.to_double() / height.to_double()
  let fov_scale = 0.50

  let buf = @buffer.new(size_hint=width * height * 4)
  let spp = 3

  for py = 0; py < height; py = py + 1 {
    for px = 0; px < width; px = px + 1 {
      let mut sum = Vec3::zero()
      for _s = 0; _s < spp; _s = _s + 1 {
        let sx = ((px.to_double() + rng.next_f64()) / width.to_double()) * 2.0 - 1.0
        let sy = 1.0 - ((py.to_double() + rng.next_f64()) / height.to_double()) * 2.0
        let rd = fwd.add(right.scale(sx * aspect * fov_scale)).add(up.scale(sy * fov_scale)).normalize()
        sum = sum.add(trace_volume_path(vol, cam_pos, rd, sun_dir, sun_rad, rng, stats))
      }
      let col = sum.scale(1.0 / spp.to_double())

      let aces = fn(v : Double) -> Byte {
        let mapped = clamp_d((v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14), 0.0, 1.0)
        (@math.pow(mapped, 1.0 / 2.2) * 255.0 + 0.5).to_int().to_byte()
      }
      buf.write_byte(aces(col.x))
      buf.write_byte(aces(col.y))
      buf.write_byte(aces(col.z))
      buf.write_byte(b'\xFF')
    }
  }

  { rgba: buf, vol, stats }
}
