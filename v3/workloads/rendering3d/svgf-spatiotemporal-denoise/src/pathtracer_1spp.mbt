/// 1-spp Monte Carlo Path Tracer producing G-Buffer + demodulated noisy irradiance.

pub struct GBufferPixel {
  valid : Bool
  pos : Vec3
  normal : Vec3
  depth : Double
  albedo : Vec3
  emission : Vec3
  mesh_id : Int
  prev_u : Double
  prev_v : Double
  noisy_irrad : Vec3
}

fn sample_direct_light(scene : Scene, pos : Vec3, n : Vec3, rng : Pcg32) -> Vec3 {
  let u1 = rng.next_f64() * 2.0 - 1.0
  let phi = TAU * rng.next_f64()
  let r_xy = max_d(0.0, 1.0 - u1 * u1).sqrt()
  let lp = scene.light_pos.add(
    Vec3::new(r_xy * cos_d(phi), u1, r_xy * sin_d(phi)).scale(scene.light_radius * 0.45),
  )
  let to_l = lp.sub(pos)
  let dist2 = to_l.len_sq()
  let dist = dist2.sqrt()
  let ldir = to_l.scale(1.0 / max_d(dist, 1.0e-5))
  let cos_n = n.dot(ldir)
  if cos_n <= 1.0e-4 {
    return Vec3::zero()
  }
  let sh_hit = scene.trace(pos.add(n.scale(1.0e-3)), ldir, dist - 0.02)
  if sh_hit.hit && sh_hit.mesh_id != 99 {
    return Vec3::zero()
  }
  let geom = cos_n / (dist2 + 0.15)
  scene.light_emit.scale(geom * 0.35)
}

pub fn render_1spp_gbuffer(
  scene : Scene,
  cam : Camera,
  prev_cam : Camera?,
  rng : Pcg32,
) -> Array[GBufferPixel] {
  let n_px = cam.width * cam.height
  let gbuf : Array[GBufferPixel] = Array::make(
    n_px,
    {
      valid: false,
      pos: Vec3::zero(),
      normal: Vec3::new(0.0, 1.0, 0.0),
      depth: 100.0,
      albedo: Vec3::zero(),
      emission: Vec3::zero(),
      mesh_id: -1,
      prev_u: -10.0,
      prev_v: -10.0,
      noisy_irrad: Vec3::zero(),
    },
  )

  for py = 0; py < cam.height; py = py + 1 {
    for px = 0; px < cam.width; px = px + 1 {
      let idx = py * cam.width + px
      let dir = cam.ray_dir(px, py, 0.5, 0.5)
      let hit = scene.trace(cam.eye, dir, 60.0)
      if !hit.hit {
        gbuf[idx] = {
          valid: false,
          pos: Vec3::zero(),
          normal: Vec3::new(0.0, 1.0, 0.0),
          depth: 60.0,
          albedo: Vec3::new(1.0, 1.0, 1.0),
          emission: hit.emission,
          mesh_id: -1,
          prev_u: -10.0,
          prev_v: -10.0,
          noisy_irrad: hit.emission,
        }
        continue
      }

      let (pu, pv) = match prev_cam {
        Some(pc) => pc.project_uv(hit.pos)
        None => (-10.0, -10.0)
      }

      if hit.mesh_id == 99 {
        gbuf[idx] = {
          valid: true,
          pos: hit.pos,
          normal: hit.normal,
          depth: hit.t,
          albedo: Vec3::new(1.0, 1.0, 1.0),
          emission: hit.emission,
          mesh_id: hit.mesh_id,
          prev_u: pu,
          prev_v: pv,
          noisy_irrad: hit.emission,
        }
        continue
      }

      // Direct NEE
      let direct = sample_direct_light(scene, hit.pos, hit.normal, rng)

      // 1-spp Cosine-weighted Indirect Bounce
      let u1 = rng.next_f64()
      let u2 = rng.next_f64()
      let r = u1.sqrt()
      let phi = TAU * u2
      let local_d = Vec3::new(r * cos_d(phi), r * sin_d(phi), max_d(0.0, 1.0 - u1).sqrt())
      let onb = Onb::from_normal(hit.normal)
      let bounce_dir = onb.to_world(local_d).norm()
      let b_hit = scene.trace(hit.pos.add(hit.normal.scale(1.0e-3)), bounce_dir, 40.0)
      let indirect = if b_hit.hit {
        if b_hit.mesh_id == 99 {
          b_hit.emission.scale(0.35)
        } else {
          let b_direct = sample_direct_light(scene, b_hit.pos, b_hit.normal, rng)
          b_hit.albedo.mul(b_direct)
        }
      } else {
        b_hit.emission
      }

      // Demodulated irradiance = direct + indirect (albedo multiplied back after À-Trous)
      let irrad = direct.add(indirect)
      gbuf[idx] = {
        valid: true,
        pos: hit.pos,
        normal: hit.normal,
        depth: hit.t,
        albedo: hit.albedo,
        emission: hit.emission,
        mesh_id: hit.mesh_id,
        prev_u: pu,
        prev_v: pv,
        noisy_irrad: irrad,
      }
    }
  }
  gbuf
}
