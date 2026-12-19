pub struct Camera {
  eye : Vec3
  forward : Vec3
  right : Vec3
  up : Vec3
  tan_half_fov : Double
  aspect : Double
}

pub fn Camera::for_frame(frame : Int, width : Int, height : Int) -> Camera {
  let t = frame.to_double() * 0.16
  let eye = Vec3::new(0.28 * sin_d(t), 1.95 + 0.06 * cos_d(t), 3.35 - 0.10 * t)
  let look_at = Vec3::new(0.0, 1.75, -2.0)
  let forward = look_at.sub(eye).norm()
  let right = forward.cross(Vec3::new(0.0, 1.0, 0.0)).norm()
  let up = right.cross(forward).norm()
  let aspect = width.to_double() / height.to_double()
  { eye, forward, right, up, tan_half_fov: 0.56, aspect }
}

pub fn Camera::primary_ray(
  self : Camera,
  px : Double,
  py : Double,
  width : Int,
  height : Int,
) -> Ray raise GiError {
  let ndc_x = (2.0 * px / width.to_double()) - 1.0
  let ndc_y = 1.0 - (2.0 * py / height.to_double())
  let dir = self.forward
    .add(self.right.scale(ndc_x * self.tan_half_fov * self.aspect))
    .add(self.up.scale(ndc_y * self.tan_half_fov))
  Ray::new(self.eye, dir)
}

pub fn Camera::project_pixel(
  self : Camera,
  world_pos : Vec3,
  width : Int,
  height : Int,
) -> (Double, Double, Bool) {
  let rel = world_pos.sub(self.eye)
  let z = rel.dot(self.forward)
  if z <= 0.05 {
    return (0.0, 0.0, false)
  }
  let x = rel.dot(self.right) / (z * self.tan_half_fov * self.aspect)
  let y = rel.dot(self.up) / (z * self.tan_half_fov)
  if x < -1.0 || x > 1.0 || y < -1.0 || y > 1.0 {
    return (0.0, 0.0, false)
  }
  let px = (x * 0.5 + 0.5) * width.to_double()
  let py = (0.5 - y * 0.5) * height.to_double()
  (px, py, true)
}

pub struct GBufferPixel {
  pos : Vec3
  normal : Vec3
  albedo : Vec3
  emission : Vec3
  depth : Double
  prev_x : Int
  prev_y : Int
  has_prev : Bool
  valid : Bool
}

pub fn GBufferPixel::empty() -> GBufferPixel {
  {
    pos: Vec3::zero(),
    normal: Vec3::new(0.0, 1.0, 0.0),
    albedo: Vec3::zero(),
    emission: Vec3::zero(),
    depth: 1.0e30,
    prev_x: -1,
    prev_y: -1,
    has_prev: false,
    valid: false,
  }
}

pub fn GBufferPixel::is_similar(self : GBufferPixel, o : GBufferPixel) -> Bool {
  if !self.valid || !o.valid {
    return false
  }
  if self.normal.dot(o.normal) < 0.86 {
    return false
  }
  let rel_d = abs_d(self.depth - o.depth) / max_d(self.depth, 0.01)
  rel_d < 0.14
}

pub fn build_gbuffer(
  scene : Scene,
  cam : Camera,
  prev_cam : Camera?,
  width : Int,
  height : Int,
) -> Array[GBufferPixel] {
  let gbuf : Array[GBufferPixel] = []
  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      let px = x.to_double() + 0.5
      let py = y.to_double() + 0.5
      let hit_opt = try {
        let ray = cam.primary_ray(px, py, width, height)
        trace_closest(scene, ray, 100.0)
      } catch {
        _ => None
      }
      match hit_opt {
        Some(h) => {
          let mat = scene.materials[h.mat_id]
          let mut prev_x = -1
          let mut prev_y = -1
          let mut has_prev = false
          match prev_cam {
            Some(pc) => {
              let (ppx, ppy, ok) = pc.project_pixel(h.pos, width, height)
              if ok {
                prev_x = ppx.to_int()
                prev_y = ppy.to_int()
                if prev_x >= 0 && prev_x < width && prev_y >= 0 && prev_y < height {
                  has_prev = true
                }
              }
            }
            None => ()
          }
          gbuf.push({
            pos: h.pos,
            normal: h.normal,
            albedo: mat.albedo,
            emission: mat.emission,
            depth: h.t,
            prev_x,
            prev_y,
            has_prev,
            valid: true,
          })
        }
        None => gbuf.push(GBufferPixel::empty())
      }
    }
  }
  gbuf
}

/// Pass 1: Trace 1-bounce diffuse indirect sample points (x_v -> x_s) + NEE at x_s.
pub fn initial_gi_sampling_pass(
  scene : Scene,
  gbuf : Array[GBufferPixel],
  rng : Pcg32,
  spatial_cache : @hashmap.HashMap[Int, Vec3],
) -> (Array[GiReservoir], Array[Vec3], Int) {
  let n = gbuf.length()
  let reservoirs : Array[GiReservoir] = []
  let direct_radiance : Array[Vec3] = []
  let mut valid_samples = 0

  for i = 0; i < n; i = i + 1 {
    let g = gbuf[i]
    let res = GiReservoir::empty()
    if !g.valid {
      reservoirs.push(res)
      direct_radiance.push(Vec3::zero())
      continue
    }

    // Direct illumination at primary surface (emission + NEE)
    let mat_primary : Material = {
      albedo: g.albedo,
      emission: g.emission,
      roughness: 0.9,
      specular_prob: 0.0,
    }
    let direct = g.emission.add(eval_direct_nee(scene, g.pos, g.normal, mat_primary, rng))
    direct_radiance.push(direct)

    // Generate 2 initial 1-bounce indirect path candidates per pixel
    for _c = 0; _c < 2; _c = _c + 1 {
      let (dir, pdf_omega) = sample_cosine_hemisphere(g.normal, rng.next_f64(), rng.next_f64())
      let bounce_hit = try {
        let ray = Ray::new(g.pos.add(g.normal.scale(2.5e-3)), dir)
        trace_closest(scene, ray, 50.0)
      } catch {
        _ => None
      }
      match bounce_hit {
        Some(h2) => {
          let mat2 = scene.materials[h2.mat_id]
          // Outgoing radiance L_o(x_s -> x_v) = emission(x_s) + NEE_direct(x_s)
          let lo_s = mat2.emission.add(eval_direct_nee(scene, h2.pos, h2.normal, mat2, rng))
          let sp : SamplePoint = {
            xv: g.pos,
            nv: g.normal,
            xs: h2.pos,
            ns: h2.normal,
            lo: lo_s,
            valid: true,
          }
          let p_hat = eval_gi_target_pdf(g.pos, g.normal, g.albedo, sp)
          let weight = if pdf_omega > 1.0e-7 { p_hat / pdf_omega } else { 0.0 }
          res.update_sample(sp, weight, p_hat, rng)
          if p_hat > 0.0 {
            valid_samples = valid_samples + 1
            // Record sample-point radiance into spatial voxel cache
            let kx = ((h2.pos.x + 4.0) * 4.0).to_int()
            let ky = ((h2.pos.y + 1.0) * 4.0).to_int()
            let kz = ((h2.pos.z + 6.0) * 4.0).to_int()
            let cell_key = (kx * 73856093) ^ (ky * 19349663) ^ (kz * 83492791)
            match spatial_cache.get(cell_key) {
              Some(prev_c) => spatial_cache.set(cell_key, prev_c.add(lo_s).scale(0.5))
              None => spatial_cache.set(cell_key, lo_s)
            }
          }
        }
        None => {
          res.m = res.m + 1
        }
      }
    }
    res.finalize_w()
    reservoirs.push(res)
  }

  (reservoirs, direct_radiance, valid_samples)
}

/// Pass 2: Temporal Reuse with motion back-projection, Jacobian shift map, and M-clamping.
pub fn temporal_gi_reuse_pass(
  curr_res : Array[GiReservoir],
  prev_res : Array[GiReservoir],
  curr_gbuf : Array[GBufferPixel],
  prev_gbuf : Array[GBufferPixel],
  width : Int,
  height : Int,
  rng : Pcg32,
) -> (Array[GiReservoir], Int) {
  let out : Array[GiReservoir] = []
  let mut jac_rejects = 0

  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      let idx = y * width + x
      let g = curr_gbuf[idx]
      let c_r = curr_res[idx]
      if !g.valid || !g.has_prev {
        out.push(c_r.clone_res())
        continue
      }
      let pidx = g.prev_y * width + g.prev_x
      let pg = prev_gbuf[pidx]
      let p_r = prev_res[pidx]
      if !g.is_similar(pg) || !p_r.sample.valid || p_r.age >= 12 {
        out.push(c_r.clone_res())
        continue
      }

      let jac = try {
        compute_shift_jacobian(g.pos, p_r.sample)
      } catch {
        _ => {
          jac_rejects = jac_rejects + 1
          out.push(c_r.clone_res())
          continue
        }
      }

      let clamped_pm = if p_r.m > 20 * c_r.m { 20 * c_r.m } else { p_r.m }
      let mc = max_d(c_r.m.to_double(), 1.0)
      let mp = max_d(clamped_pm.to_double(), 1.0)

      let p_prev_at_curr = eval_gi_target_pdf(g.pos, g.normal, g.albedo, p_r.sample) / jac
      let p_curr_at_prev = if c_r.sample.valid {
        try {
          let j_inv = compute_shift_jacobian(pg.pos, c_r.sample)
          eval_gi_target_pdf(pg.pos, pg.normal, pg.albedo, c_r.sample) / j_inv
        } catch {
          _ => 0.0
        }
      } else {
        0.0
      }

      let den_c = mc * c_r.target_pdf + mp * p_curr_at_prev
      let mis_c = if den_c > 1.0e-8 { (mc * c_r.target_pdf) / den_c } else { 1.0 }
      let den_p = mc * p_prev_at_curr + mp * p_r.target_pdf
      let mis_p = if den_p > 1.0e-8 { (mp * p_r.target_pdf) / den_p } else { 0.0 }

      let merged = GiReservoir::empty()
      if c_r.sample.valid && c_r.w_ucw > 0.0 {
        let wc = mis_c * c_r.target_pdf * c_r.w_ucw
        merged.w_sum = merged.w_sum + wc
        merged.sample = c_r.sample
        merged.target_pdf = c_r.target_pdf
        merged.age = 0
      }
      merged.merge_shifted(p_r, g.pos, g.normal, g.albedo, mis_p, jac, rng)
      merged.m = if c_r.m + clamped_pm > 60 { 60 } else { c_r.m + clamped_pm }
      merged.age = merged.age + 1
      if merged.sample.valid && merged.target_pdf > 1.0e-8 {
        merged.w_ucw = merged.w_sum / merged.target_pdf
      } else {
        merged.w_ucw = 0.0
      }
      out.push(merged)
    }
  }
  (out, jac_rejects)
}

/// Pass 3: Spatial Reuse with Jacobian solid-angle shift, visibility ray validation, and pairwise MIS.
pub fn spatial_gi_reuse_pass(
  scene : Scene,
  src_res : Array[GiReservoir],
  gbuf : Array[GBufferPixel],
  width : Int,
  height : Int,
  radius : Double,
  num_neighbors : Int,
  rng : Pcg32,
) -> (Array[GiReservoir], Int, Int) {
  let out : Array[GiReservoir] = []
  let mut vis_rays = 0
  let mut jac_rejects = 0

  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      let idx = y * width + x
      let g = gbuf[idx]
      let center = src_res[idx]
      if !g.valid {
        out.push(GiReservoir::empty())
        continue
      }

      let neighbors : Array[Int] = []
      for _k = 0; _k < num_neighbors; _k = _k + 1 {
        let ang = rng.next_f64() * TAU
        let rad = rng.next_f64().sqrt() * radius
        let nx = (x.to_double() + rad * cos_d(ang)).to_int()
        let ny = (y.to_double() + rad * sin_d(ang)).to_int()
        if nx >= 0 && nx < width && ny >= 0 && ny < height {
          let nidx = ny * width + nx
          if nidx != idx && g.is_similar(gbuf[nidx]) {
            neighbors.push(nidx)
          }
        }
      }

      let inv_k = 1.0 / (neighbors.length() + 1).to_double()
      let mc = max_d(center.m.to_double(), 1.0)
      let mut canonical_mis = inv_k
      let mut m_total = center.m
      let merged = GiReservoir::empty()

      for k = 0; k < neighbors.length(); k = k + 1 {
        let nidx = neighbors[k]
        let ng = gbuf[nidx]
        let nr = src_res[nidx]
        let mn = max_d(nr.m.to_double(), 1.0)

        // Pairwise MIS term for center sample shifted to neighbor
        if center.sample.valid {
          let p_c_at_n = try {
            let j_cn = compute_shift_jacobian(ng.pos, center.sample)
            eval_gi_target_pdf(ng.pos, ng.normal, ng.albedo, center.sample) / j_cn
          } catch {
            _ => 0.0
          }
          let den = mc * center.target_pdf + mn * p_c_at_n
          if den > 1.0e-8 {
            canonical_mis = canonical_mis + inv_k * (mc * center.target_pdf / den)
          }
        }

        // Shift neighbor sample point x_s -> current pixel x_v with Jacobian + visibility ray
        if nr.sample.valid && nr.w_ucw > 0.0 {
          let jac_nc = try {
            compute_shift_jacobian(g.pos, nr.sample)
          } catch {
            _ => {
              jac_rejects = jac_rejects + 1
              continue
            }
          }
          let p_n_at_c = eval_gi_target_pdf(g.pos, g.normal, g.albedo, nr.sample) / jac_nc
          if p_n_at_c > 1.0e-8 {
            vis_rays = vis_rays + 1
            if is_visible(scene, g.pos, g.normal, nr.sample.xs) {
              let den = mc * p_n_at_c + mn * nr.target_pdf
              let mis_n = if den > 1.0e-8 { inv_k * (mn * nr.target_pdf / den) } else { 0.0 }
              merged.merge_shifted(nr, g.pos, g.normal, g.albedo, mis_n, jac_nc, rng)
            }
          }
        }
        m_total = m_total + nr.m
      }

      if center.sample.valid && center.w_ucw > 0.0 && center.target_pdf > 1.0e-8 {
        let wc = canonical_mis * center.target_pdf * center.w_ucw
        merged.w_sum = merged.w_sum + wc
        if !merged.sample.valid || rng.next_f64() * merged.w_sum < wc {
          merged.sample = center.sample
          merged.target_pdf = center.target_pdf
          merged.age = center.age
        }
      }

      merged.m = if m_total > 120 { 120 } else { m_total }
      if merged.sample.valid && merged.target_pdf > 1.0e-8 {
        merged.w_ucw = merged.w_sum / merged.target_pdf
      } else {
        merged.w_ucw = 0.0
      }
      out.push(merged)
    }
  }
  (out, vis_rays, jac_rejects)
}

/// Pass 4: Combine direct illumination + resampled 1-bounce ReSTIR GI indirect radiance.
pub fn shade_gi_frame(
  reservoirs : Array[GiReservoir],
  direct_radiance : Array[Vec3],
  gbuf : Array[GBufferPixel],
) -> Array[Vec3] {
  let out : Array[Vec3] = []
  for i = 0; i < gbuf.length(); i = i + 1 {
    let g = gbuf[i]
    let r = reservoirs[i]
    let mut color = direct_radiance[i]
    if g.valid && r.sample.valid && r.w_ucw > 0.0 {
      let to_s = r.sample.xs.sub(g.pos)
      let d2 = to_s.len_sq()
      if d2 > 1.0e-5 {
        let dir = to_s.scale(1.0 / d2.sqrt())
        let cos_v = max_d(0.0, g.normal.dot(dir))
        let indirect = r.sample.lo.mul(g.albedo).scale(INV_PI * cos_v * r.w_ucw)
        // Fireflies clamp for robust HDR accumulation
        let clamped_ind = Vec3::new(
          clamp_d(indirect.x, 0.0, 24.0),
          clamp_d(indirect.y, 0.0, 24.0),
          clamp_d(indirect.z, 0.0, 24.0),
        )
        color = color.add(clamped_ind)
      }
    }
    out.push(color)
  }
  out
}
