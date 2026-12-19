pub struct Camera {
  eye : Vec3
  forward : Vec3
  right : Vec3
  up : Vec3
  tan_half_fov : Double
  aspect : Double
  img_plane_dist : Double
  width : Int
  height : Int
}

pub fn Camera::new(width : Int, height : Int) -> Camera {
  let eye = Vec3::new(0.0, 1.85, 3.15)
  let look = Vec3::new(0.0, 1.35, -2.0)
  let forward = look.sub(eye).norm()
  let right = forward.cross(Vec3::new(0.0, 1.0, 0.0)).norm()
  let up = right.cross(forward).norm()
  let aspect = width.to_double() / height.to_double()
  let tan_half_fov = 0.56
  let img_plane_dist = (height.to_double() * 0.5) / tan_half_fov
  { eye, forward, right, up, tan_half_fov, aspect, img_plane_dist, width, height }
}

pub fn Camera::generate_ray(self : Camera, px : Double, py : Double) -> (Ray, Double) raise VcmError {
  let ndc_x = (2.0 * px / self.width.to_double()) - 1.0
  let ndc_y = 1.0 - (2.0 * py / self.height.to_double())
  let dir = self.forward
    .add(self.right.scale(ndc_x * self.tan_half_fov * self.aspect))
    .add(self.up.scale(ndc_y * self.tan_half_fov))
    .norm()
  let cos_cam = max_d(self.forward.dot(dir), 1.0e-4)
  let cam_pdf_w = (self.img_plane_dist * self.img_plane_dist) / (cos_cam * cos_cam * cos_cam)
  (Ray::new(self.eye, dir), cam_pdf_w)
}

/// Project a world point onto camera sensor for Light Tracing (ConnectToCamera).
/// Returns (pixel_index, cos_cam, dist_sq, cam_pdf_a).
pub fn Camera::project_point(self : Camera, pos : Vec3) -> (Int, Double, Double, Double) raise VcmError {
  let to_p = pos.sub(self.eye)
  let z = to_p.dot(self.forward)
  if z <= 0.05 {
    raise OutOfCameraBounds
  }
  let ndc_x = to_p.dot(self.right) / (z * self.tan_half_fov * self.aspect)
  let ndc_y = to_p.dot(self.up) / (z * self.tan_half_fov)
  if ndc_x < -1.0 || ndc_x >= 1.0 || ndc_y <= -1.0 || ndc_y > 1.0 {
    raise OutOfCameraBounds
  }
  let px = ((ndc_x * 0.5 + 0.5) * self.width.to_double()).to_int()
  let py = ((0.5 - ndc_y * 0.5) * self.height.to_double()).to_int()
  if px < 0 || px >= self.width || py < 0 || py >= self.height {
    raise OutOfCameraBounds
  }
  let dist_sq = to_p.len_sq()
  let cos_cam = z / dist_sq.sqrt()
  let img_to_surf = (self.img_plane_dist * self.img_plane_dist) / (cos_cam * cos_cam * cos_cam * dist_sq)
  (py * self.width + px, cos_cam, dist_sq, img_to_surf)
}

pub struct MisParams {
  n_light : Double
  eta_vcm : Double
  mis_vm_wf : Double
  mis_vc_wf : Double
  vm_norm : Double
  merge_radius : Double
}

pub fn MisParams::for_iteration(iteration : Int, n_light_paths : Int, base_radius : Double) -> MisParams {
  // Progressive photon radius shrinking: r_i = r_0 / (i + 1)^0.25 (alpha = 0.5)
  let scale = (iteration + 1).to_double().sqrt().sqrt()
  let merge_radius = max_d(base_radius / scale, 0.025)
  let n_light = n_light_paths.to_double()
  let eta_vcm = PI * merge_radius * merge_radius * n_light
  let mis_vm_wf = mis_weight(eta_vcm)
  let mis_vc_wf = mis_weight(1.0 / max_d(eta_vcm, 1.0e-8))
  let vm_norm = 1.0 / max_d(eta_vcm, 1.0e-8)
  { n_light, eta_vcm, mis_vm_wf, mis_vc_wf, vm_norm, merge_radius }
}

pub struct VcmStats {
  mut light_vertices : Int
  mut light_splats : Int
  mut nee_hits : Int
  mut vc_connections : Int
  mut vm_merges : Int
  mut tir_events : Int
}

pub fn VcmStats::new() -> VcmStats {
  { light_vertices: 0, light_splats: 0, nee_hits: 0, vc_connections: 0, vm_merges: 0, tir_events: 0 }
}

const MAX_PATH_LEN : Int = 5

/// Stage A: Trace light subpaths, store non-specular LightVertices for VC/VM, and splat to camera.
pub fn trace_light_subpaths(
  scene : Scene,
  cam : Camera,
  mis : MisParams,
  n_paths : Int,
  rng : Pcg32,
  framebuffer : Array[Vec3],
  stats : VcmStats,
) -> (Array[LightVertex], Array[Int], Array[Int]) {
  let vertices : Array[LightVertex] = []
  let path_starts : Array[Int] = []
  let path_ends : Array[Int] = []
  let tir_ref : Ref[Int] = Ref(0)
  let n_lights = scene.lights.length()
  let light_pick_prob = 1.0 / n_lights.to_double()

  for _p = 0; _p < n_paths; _p = _p + 1 {
    let start_idx = vertices.length()
    let li = (rng.next_u32().reinterpret_as_int() & 0x7fffffff) % n_lights
    let light = scene.lights[li]
    let (lpos, ln, pdf_area) = light.sample_point(rng.next_f64(), rng.next_f64())
    let (emit_dir, pdf_dir) = sample_cosine_hemisphere(ln, rng.next_f64(), rng.next_f64())
    let cos_emit = max_d(ln.dot(emit_dir), 1.0e-5)

    let direct_pdf_a = pdf_area * light_pick_prob
    let emission_pdf_w = direct_pdf_a * pdf_dir

    let mut pos = lpos.add(ln.scale(2.5e-3))
    let mut dir = emit_dir
    let mut throughput = light.emission.scale(cos_emit / max_d(emission_pdf_w, 1.0e-8))
    let mut d_vcm = mis_weight(direct_pdf_a / max_d(emission_pdf_w, 1.0e-8))
    let mut d_vc = mis_weight(cos_emit / max_d(emission_pdf_w, 1.0e-8))
    let mut d_vm = d_vc * mis.mis_vc_wf

    for path_len = 2; path_len <= MAX_PATH_LEN; path_len = path_len + 1 {
      let ray = try {
        Ray::new(pos, dir)
      } catch {
        _ => break
      }
      let hit = match scene.trace(ray, 100.0) {
        Some(h) => h
        None => break
      }
      let kind = scene.materials[hit.mat_id]
      match kind {
        Emissive(_) => break
        _ => ()
      }

      let wo = dir.neg()
      let cos_in = max_d(abs_d(hit.shading_normal.dot(wo)), 1.0e-4)
      let dist_sq = hit.t * hit.t

      // Georgiev VCM recurrence across transport segment
      d_vcm = d_vcm * mis_weight(dist_sq) / mis_weight(cos_in)
      d_vc = d_vc / mis_weight(cos_in)
      d_vm = d_vm / mis_weight(cos_in)

      if !kind.is_delta() {
        // Store vertex in light subpath list (indexed into spatial HashGrid afterward)
        vertices.push({
          pos: hit.pos,
          normal: hit.shading_normal,
          wo,
          throughput,
          d_vcm,
          d_vc,
          d_vm,
          path_len,
          mat_id: hit.mat_id,
        })
        stats.light_vertices = stats.light_vertices + 1

        // Light Tracing: Connect light vertex directly to camera sensor (s >= 2, t = 1)
        let proj = try {
          Some(cam.project_point(hit.pos))
        } catch {
          _ => None
        }
        match proj {
          Some((pidx, _cos_cam, _d2, cam_pdf_a)) => {
            let to_cam = cam.eye.sub(hit.pos).norm()
            let cos_surf = hit.shading_normal.dot(to_cam)
            if cos_surf > 1.0e-4 && scene.visible(hit.pos, hit.shading_normal, cam.eye) {
              let ev = eval_bsdf(kind, hit.shading_normal, wo, to_cam)
              if ev.fwd_pdf_w > 1.0e-8 {
                let w_light = mis_weight(cam_pdf_a / mis.n_light) *
                  (mis.mis_vm_wf + d_vcm + d_vc * mis_weight(ev.rev_pdf_w))
                let mis_w = 1.0 / (w_light + 1.0)
                let splat = throughput.mul(ev.f).scale((cam_pdf_a * cos_surf * mis_w) / mis.n_light)
                let clamped = Vec3::new(
                  clamp_d(splat.x, 0.0, 12.0),
                  clamp_d(splat.y, 0.0, 12.0),
                  clamp_d(splat.z, 0.0, 12.0),
                )
                framebuffer[pidx] = framebuffer[pidx].add(clamped)
                stats.light_splats = stats.light_splats + 1
              }
            }
          }
          None => ()
        }
      }

      if path_len == MAX_PATH_LEN {
        break
      }

      // Sample continuation bounce on light subpath
      let bs = sample_bsdf(kind, hit.geom_normal, wo, rng, tir_ref)
      if !bs.valid || bs.pdf_w <= 1.0e-8 {
        break
      }
      let cont_p = kind.continuation_prob()
      if path_len >= 3 && rng.next_f64() > cont_p {
        break
      }
      let rr_prob = if path_len >= 3 { cont_p } else { 1.0 }
      let eff_pdf = bs.pdf_w * rr_prob
      let eff_rev = bs.rev_pdf_w * rr_prob

      if bs.is_delta {
        d_vcm = 0.0
        d_vc = d_vc * mis_weight(bs.cos_theta)
        d_vm = d_vm * mis_weight(bs.cos_theta)
      } else {
        let new_vc = mis_weight(bs.cos_theta / eff_pdf) *
          (d_vc * mis_weight(eff_rev) + d_vcm + mis.mis_vm_wf)
        let new_vm = mis_weight(bs.cos_theta / eff_pdf) *
          (d_vm * mis_weight(eff_rev) + d_vcm * mis.mis_vc_wf + 1.0)
        d_vc = new_vc
        d_vm = new_vm
        d_vcm = mis_weight(1.0 / eff_pdf)
      }

      throughput = throughput.mul(bs.f).scale(bs.cos_theta / eff_pdf)
      let offset_n = if hit.geom_normal.dot(bs.wi) >= 0.0 { hit.geom_normal } else { hit.geom_normal.neg() }
      pos = hit.pos.add(offset_n.scale(2.5e-3))
      dir = bs.wi
    }

    path_starts.push(start_idx)
    path_ends.push(vertices.length())
  }

  stats.tir_events = stats.tir_events + tir_ref.val
  (vertices, path_starts, path_ends)
}

/// Stage B: Trace camera subpaths performing Direct Hit, NEE, BDPT Vertex Connection (VC),
/// and Spatial Hash-Grid Photon Vertex Merging (VM) unified under Georgiev VCM MIS!
pub fn trace_camera_subpaths(
  scene : Scene,
  cam : Camera,
  mis : MisParams,
  light_vertices : Array[LightVertex],
  path_starts : Array[Int],
  path_ends : Array[Int],
  grid : LightHashGrid,
  rng : Pcg32,
  framebuffer : Array[Vec3],
  stats : VcmStats,
) -> Unit {
  let tir_ref : Ref[Int] = Ref(0)
  let n_lights = scene.lights.length()
  let light_pick_prob = 1.0 / n_lights.to_double()

  for y = 0; y < cam.height; y = y + 1 {
    for x = 0; x < cam.width; x = x + 1 {
      let pidx = y * cam.width + x
      let px = x.to_double() + rng.next_f64()
      let py = y.to_double() + rng.next_f64()

      let (init_ray, cam_pdf_w) = try {
        cam.generate_ray(px, py)
      } catch {
        _ => continue
      }

      let mut pos = init_ray.origin
      let mut dir = init_ray.dir
      let mut throughput = Vec3::one()
      let mut d_vcm = mis_weight(mis.n_light / max_d(cam_pdf_w, 1.0e-8))
      let mut d_vc = 0.0
      let mut d_vm = 0.0
      let mut pixel_rad = Vec3::zero()

      for path_len = 1; path_len <= MAX_PATH_LEN; path_len = path_len + 1 {
        let ray = try {
          Ray::new(pos, dir)
        } catch {
          _ => break
        }
        let hit = match scene.trace(ray, 100.0) {
          Some(h) => h
          None => break
        }

        let wo = dir.neg()
        let cos_in = max_d(abs_d(hit.shading_normal.dot(wo)), 1.0e-4)
        let dist_sq = hit.t * hit.t

        // Update VCM MIS state along eye segment
        d_vcm = d_vcm * mis_weight(dist_sq) / mis_weight(cos_in)
        d_vc = d_vc / mis_weight(cos_in)
        d_vm = d_vm / mis_weight(cos_in)

        let kind = scene.materials[hit.mat_id]
        match kind {
          Emissive(rad) => {
            // Technique 1: Eye ray directly hits area light
            if path_len == 1 {
              pixel_rad = pixel_rad.add(throughput.mul(rad))
            } else if hit.light_id >= 0 {
              let light = scene.lights[hit.light_id]
              let cos_l = light.normal.dot(wo)
              if cos_l > 1.0e-4 {
                let direct_pdf_a = (1.0 / light.area) * light_pick_prob
                let emit_pdf_w = direct_pdf_a * (cos_l * INV_PI)
                let w_cam = mis_weight(direct_pdf_a) * d_vcm + mis_weight(emit_pdf_w) * d_vc
                let mis_w = 1.0 / (1.0 + w_cam)
                pixel_rad = pixel_rad.add(throughput.mul(rad).scale(mis_w))
              }
            }
            break
          }
          _ => ()
        }

        if !kind.is_delta() {
          // Technique 2: Next Event Estimation (NEE) - Connect to Light
          let li = (rng.next_u32().reinterpret_as_int() & 0x7fffffff) % n_lights
          let light = scene.lights[li]
          let (lpos, ln, pdf_area) = light.sample_point(rng.next_f64(), rng.next_f64())
          let to_l = lpos.sub(hit.pos)
          let ld2 = to_l.len_sq()
          if ld2 > 1.0e-5 {
            let ldist = ld2.sqrt()
            let ldir = to_l.scale(1.0 / ldist)
            let cos_s = hit.shading_normal.dot(ldir)
            let cos_l = ln.dot(ldir.neg())
            if cos_s > 1.0e-4 && cos_l > 1.0e-4 && scene.visible(hit.pos, hit.shading_normal, lpos) {
              let ev = eval_bsdf(kind, hit.shading_normal, wo, ldir)
              if ev.fwd_pdf_w > 1.0e-8 {
                let direct_pdf_w = (pdf_area * light_pick_prob * ld2) / cos_l
                let emit_pdf_w = pdf_area * light_pick_prob * (cos_l * INV_PI)
                let w_light = mis_weight(ev.fwd_pdf_w / max_d(direct_pdf_w, 1.0e-8))
                let w_cam = mis_weight((emit_pdf_w * cos_s) / max_d(direct_pdf_w * cos_l, 1.0e-8)) *
                  (mis.mis_vm_wf + d_vcm + d_vc * mis_weight(ev.rev_pdf_w))
                let mis_w = 1.0 / (w_light + 1.0 + w_cam)
                let contrib = throughput.mul(ev.f).mul(light.emission).scale((cos_s * mis_w) / max_d(direct_pdf_w, 1.0e-8))
                pixel_rad = pixel_rad.add(contrib)
                stats.nee_hits = stats.nee_hits + 1
              }
            }
          }

          // Technique 3: Vertex Connection (BDPT VC) with paired light subpath vertices
          let lstart = path_starts[pidx]
          let lend = path_ends[pidx]
          for lv_i = lstart; lv_i < lend; lv_i = lv_i + 1 {
            let lv = light_vertices[lv_i]
            if path_len + lv.path_len > MAX_PATH_LEN + 1 {
              continue
            }
            let conn = lv.pos.sub(hit.pos)
            let cd2 = conn.len_sq()
            if cd2 < 1.0e-4 {
              continue
            }
            let cdir = conn.scale(1.0 / cd2.sqrt())
            let cos_e = hit.shading_normal.dot(cdir)
            let cos_lv = lv.normal.dot(cdir.neg())
            if cos_e <= 1.0e-4 || cos_lv <= 1.0e-4 {
              continue
            }
            let ev_e = eval_bsdf(kind, hit.shading_normal, wo, cdir)
            let ev_l = eval_bsdf(scene.materials[lv.mat_id], lv.normal, lv.wo, cdir.neg())
            if ev_e.fwd_pdf_w <= 1.0e-8 || ev_l.fwd_pdf_w <= 1.0e-8 {
              continue
            }
            if !scene.visible(hit.pos, hit.shading_normal, lv.pos) {
              continue
            }
            let geom = (cos_e * cos_lv) / (cd2 + 1.0e-4)
            let cam_pdf_a = (ev_e.fwd_pdf_w * cos_lv) / cd2
            let light_pdf_a = (ev_l.fwd_pdf_w * cos_e) / cd2
            let w_light = mis_weight(cam_pdf_a) *
              (mis.mis_vm_wf + lv.d_vcm + lv.d_vc * mis_weight(ev_l.rev_pdf_w))
            let w_cam = mis_weight(light_pdf_a) *
              (mis.mis_vm_wf + d_vcm + d_vc * mis_weight(ev_e.rev_pdf_w))
            let mis_w = 1.0 / (w_light + 1.0 + w_cam)
            let vc_rad = throughput.mul(ev_e.f).mul(lv.throughput).mul(ev_l.f).scale(geom * mis_w)
            pixel_rad = pixel_rad.add(vc_rad)
            stats.vc_connections = stats.vc_connections + 1
          }

          // Technique 4: Vertex Merging (VM / Progressive Photon Merging via Spatial HashGrid!)
          let nearby = grid.query(hit.pos, light_vertices)
          let mut vm_accum = Vec3::zero()
          for k = 0; k < nearby.length(); k = k + 1 {
            let lv = light_vertices[nearby[k]]
            if path_len + lv.path_len > MAX_PATH_LEN + 1 {
              continue
            }
            if hit.shading_normal.dot(lv.normal) < 0.35 {
              continue
            }
            let ev = eval_bsdf(kind, hit.shading_normal, wo, lv.wo)
            if ev.fwd_pdf_w <= 1.0e-8 {
              continue
            }
            let d2 = lv.pos.sub(hit.pos).len_sq()
            // Epanechnikov kernel: 2 * (1 - d^2 / r^2) normalized over disk
            let kern = max_d(0.0, 2.0 * (1.0 - d2 / grid.radius_sq))
            let w_light = lv.d_vcm * mis.mis_vc_wf + lv.d_vm * mis_weight(ev.fwd_pdf_w)
            let w_cam = d_vcm * mis.mis_vc_wf + d_vm * mis_weight(ev.rev_pdf_w)
            let mis_w = 1.0 / (w_light + 1.0 + w_cam)
            vm_accum = vm_accum.add(lv.throughput.mul(ev.f).scale(mis_w * kern))
            stats.vm_merges = stats.vm_merges + 1
          }
          pixel_rad = pixel_rad.add(throughput.mul(vm_accum).scale(mis.vm_norm))
        }

        if path_len == MAX_PATH_LEN {
          break
        }

        // Sample continuation bounce on camera subpath
        let bs = sample_bsdf(kind, hit.geom_normal, wo, rng, tir_ref)
        if !bs.valid || bs.pdf_w <= 1.0e-8 {
          break
        }
        let cont_p = kind.continuation_prob()
        if path_len >= 3 && rng.next_f64() > cont_p {
          break
        }
        let rr_prob = if path_len >= 3 { cont_p } else { 1.0 }
        let eff_pdf = bs.pdf_w * rr_prob
        let eff_rev = bs.rev_pdf_w * rr_prob

        if bs.is_delta {
          d_vcm = 0.0
          d_vc = d_vc * mis_weight(bs.cos_theta)
          d_vm = d_vm * mis_weight(bs.cos_theta)
        } else {
          let new_vc = mis_weight(bs.cos_theta / eff_pdf) *
            (d_vc * mis_weight(eff_rev) + d_vcm + mis.mis_vm_wf)
          let new_vm = mis_weight(bs.cos_theta / eff_pdf) *
            (d_vm * mis_weight(eff_rev) + d_vcm * mis.mis_vc_wf + 1.0)
          d_vc = new_vc
          d_vm = new_vm
          d_vcm = mis_weight(1.0 / eff_pdf)
        }

        throughput = throughput.mul(bs.f).scale(bs.cos_theta / eff_pdf)
        let offset_n = if hit.geom_normal.dot(bs.wi) >= 0.0 { hit.geom_normal } else { hit.geom_normal.neg() }
        pos = hit.pos.add(offset_n.scale(2.5e-3))
        dir = bs.wi
      }

      let clamped = Vec3::new(
        clamp_d(pixel_rad.x, 0.0, 28.0),
        clamp_d(pixel_rad.y, 0.0, 28.0),
        clamp_d(pixel_rad.z, 0.0, 28.0),
      )
      framebuffer[pidx] = framebuffer[pidx].add(clamped)
    }
  }

  stats.tir_events = stats.tir_events + tir_ref.val
}
