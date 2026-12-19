// Spectral SMS Path Tracer with Priority-Queue Adaptive Caustic Refinement

struct RefineTask {
  priority : Double
  px : Int
  py : Int
}

impl Eq for RefineTask with equal(self, other) {
  self.priority == other.priority && self.px == other.px && self.py == other.py
}

impl Compare for RefineTask with compare(self, other) {
  if self.priority < other.priority {
    -1
  } else if self.priority > other.priority {
    1
  } else if self.px != other.px {
    self.px.compare(other.px)
  } else {
    self.py.compare(other.py)
  }
}

fn eval_environment(dir : Vec3) -> Vec3 {
  let t = clamp_d(dir.y * 0.5 + 0.5, 0.0, 1.0)
  let lo = Vec3::new(0.18, 0.20, 0.25)
  let hi = Vec3::new(0.06, 0.11, 0.22)
  lo.scale(1.0 - t).add(hi.scale(t))
}

fn floor_albedo(base : Vec3, u : Double, v : Double) -> Vec3 {
  let cx = @math.floor(u * 1.4).to_int()
  let cz = @math.floor(v * 1.4).to_int()
  if ((cx + cz) & 1) != 0 {
    base.scale(0.76)
  } else {
    base
  }
}

// Tail-recursive path integration combining direct lighting, recursive specular Fresnel,
// and Specular Manifold Sampling (SMS) Newton walks on diffuse receivers.
fn trace_path_tail(
  scene : Scene,
  ray : Ray,
  depth : Int,
  throughput : Vec3,
  accum : Vec3,
  rng : Rng,
  sms_trials : Int,
  stats : ManifoldStats,
) -> Vec3 {
  if depth <= 0 {
    return accum
  }
  match trace_scene(scene, ray, 1.0e-4, 1.0e6) {
    None => accum.add(throughput.mul(eval_environment(ray.dir)))
    Some(hit) => {
      let obj = scene.objects[hit.obj_id]
      match obj.material {
        Diffuse(base_col) => {
          let n = if hit.n.dot(ray.dir) < 0.0 { hit.n } else { hit.n.neg() }
          let albedo = if hit.obj_id == scene.floor_id {
            floor_albedo(base_col, hit.u, hit.v)
          } else {
            base_col
          }

          // Direct illumination from point light (with occlusion check)
          let to_l = scene.light.pos.sub(hit.p)
          let dist2 = to_l.norm_sq()
          let ldir = to_l.scale(1.0 / dist2.sqrt())
          let ndotl = max_d(0.0, n.dot(ldir))
          let mut direct = Vec3::zero()
          if ndotl > 1.0e-4 && visible_between(scene, hit.p, scene.light.pos, hit.obj_id, -1) {
            let atten = 1.0 / (1.0 + 0.12 * dist2)
            direct = albedo.mul(scene.light.intensity).scale(ndotl * atten * 0.318309886)
          }

          // Subtle ambient fill
          let ambient = albedo.scale(0.08)

          // Specular Manifold Sampling (SMS) caustic illumination on the floor receiver!
          let caustic = if hit.obj_id == scene.floor_id && sms_trials > 0 {
            let c_in = sample_sms_caustics(scene, hit.p, n, hit.obj_id, rng, sms_trials, stats)
            albedo.mul(c_in).scale(0.318309886)
          } else {
            Vec3::zero()
          }

          accum.add(throughput.mul(direct.add(ambient).add(caustic)))
        }
        Conductor(tint) => {
          let n = if hit.n.dot(ray.dir) < 0.0 { hit.n } else { hit.n.neg() }
          let refl_dir = ray.dir.reflect(n).normalize()
          let next_ray : Ray = { orig: hit.p.add(n.scale(1.0e-3)), dir: refl_dir }
          let next_tp = throughput.mul(tint).scale(0.92)
          trace_path_tail(scene, next_ray, depth - 1, next_tp, accum, rng, sms_trials, stats)
        }
        Dielectric(_, eta_g, _) => {
          let entering = ray.dir.dot(hit.n) < 0.0
          let n = if entering { hit.n } else { hit.n.neg() }
          let eta_i = if entering { 1.0 } else { eta_g }
          let eta_t = if entering { eta_g } else { 1.0 }
          let cos_i = abs_d(ray.dir.dot(n))
          let f_r = fresnel_dielectric(cos_i, eta_i, eta_t)

          if rng.next_f64() < f_r {
            let refl_dir = ray.dir.reflect(n).normalize()
            let next_ray : Ray = { orig: hit.p.add(n.scale(1.0e-3)), dir: refl_dir }
            trace_path_tail(scene, next_ray, depth - 1, throughput.scale(0.96), accum, rng, sms_trials, stats)
          } else {
            match refract_ray(ray.dir, n, eta_i / eta_t) {
              Some(refr_dir) => {
                let tint = if hit.obj_id == scene.water_id {
                  Vec3::new(0.88, 0.96, 1.0)
                } else {
                  Vec3::new(0.97, 0.99, 1.0)
                }
                let next_ray : Ray = { orig: hit.p.sub(n.scale(1.0e-3)), dir: refr_dir }
                trace_path_tail(scene, next_ray, depth - 1, throughput.mul(tint), accum, rng, sms_trials, stats)
              }
              None => {
                // Total internal reflection fallback
                let refl_dir = ray.dir.reflect(n).normalize()
                let next_ray : Ray = { orig: hit.p.add(n.scale(1.0e-3)), dir: refl_dir }
                trace_path_tail(scene, next_ray, depth - 1, throughput.scale(0.95), accum, rng, sms_trials, stats)
              }
            }
          }
        }
      }
    }
  }
}

fn tonemap_byte(x : Double) -> Byte {
  let v = max_d(0.0, x)
  let num = v * (2.51 * v + 0.03)
  let den = v * (2.43 * v + 0.59) + 0.14
  let y = clamp_d(num / den, 0.0, 1.0)
  let gamma = @math.pow(y, 1.0 / 2.2)
  let iv = clamp_d(gamma * 255.0 + 0.5, 0.0, 255.0).to_int()
  iv.to_byte()
}

struct RenderResult {
  rgba : @buffer.Buffer
  stats : ManifoldStats
  refined_pixels : Int
}

fn render_sms_caustics(width : Int, height : Int) -> RenderResult {
  let scene = build_caustic_scene()
  let stats = ManifoldStats::new()

  let cam_pos = Vec3::new(0.15, 2.75, 4.35)
  let cam_target = Vec3::new(0.05, 0.45, -0.35)
  let forward = cam_target.sub(cam_pos).normalize()
  let right = forward.cross(Vec3::new(0.0, 1.0, 0.0)).normalize()
  let up = right.cross(forward).normalize()

  let aspect = width.to_double() / height.to_double()
  let half_h = @math.tan(0.5 * 44.0 * 3.14159265359 / 180.0)
  let half_w = half_h * aspect

  let total = width * height
  let hdr_r : Array[Double] = Array::make(total, 0.0)
  let hdr_g : Array[Double] = Array::make(total, 0.0)
  let hdr_b : Array[Double] = Array::make(total, 0.0)

  // Pass 1: Primary ray + SMS caustic manifold walks across full image
  for py = 0; py < height; py = py + 1 {
    for px = 0; px < width; px = px + 1 {
      let seed = 0xCA0571C5A1B2C3D4UL ^
        (py.to_uint64() * 1315423911UL + px.to_uint64() * 2654435761UL)
      let rng = Rng::new(seed)
      let ndc_x = ((px.to_double() + 0.5) / width.to_double()) * 2.0 - 1.0
      let ndc_y = 1.0 - ((py.to_double() + 0.5) / height.to_double()) * 2.0
      let dir = forward.add(right.scale(ndc_x * half_w)).add(up.scale(ndc_y * half_h)).normalize()
      let col = trace_path_tail(
        scene,
        { orig: cam_pos, dir },
        4,
        Vec3::splat(1.0),
        Vec3::zero(),
        rng,
        2,
        stats,
      )
      let idx = py * width + px
      hdr_r[idx] = col.x
      hdr_g[idx] = col.y
      hdr_b[idx] = col.z
    }
  }

  // Pass 2: Priority-queue adaptive refinement of sharp caustic edges (high luminance gradient)
  let pq : @priority_queue.PriorityQueue[RefineTask] = @priority_queue.new()
  for py = 1; py < height - 1; py = py + 1 {
    for px = 1; px < width - 1; px = px + 1 {
      let i = py * width + px
      let lum = 0.2126 * hdr_r[i] + 0.7152 * hdr_g[i] + 0.0722 * hdr_b[i]
      let l_l = 0.2126 * hdr_r[i - 1] + 0.7152 * hdr_g[i - 1] + 0.0722 * hdr_b[i - 1]
      let l_r = 0.2126 * hdr_r[i + 1] + 0.7152 * hdr_g[i + 1] + 0.0722 * hdr_b[i + 1]
      let l_u = 0.2126 * hdr_r[i - width] + 0.7152 * hdr_g[i - width] + 0.0722 * hdr_b[i - width]
      let l_d = 0.2126 * hdr_r[i + width] + 0.7152 * hdr_g[i + width] + 0.0722 * hdr_b[i + width]
      let grad = abs_d(l_r - l_l) + abs_d(l_d - l_u) + abs_d(4.0 * lum - l_l - l_r - l_u - l_d)
      if grad > 0.15 {
        pq.push({ priority: grad, px, py })
      }
    }
  }

  let mut refined = 0
  let max_refine = 192
  while refined < max_refine {
    match pq.pop() {
      None => break
      Some(task) => {
        let px = task.px
        let py = task.py
        let idx = py * width + px
        let rng = Rng::new(
          0xF3F1A7ED00001337UL ^ (py.to_uint64() * 6364136223846793005UL + px.to_uint64()),
        )
        let mut sr = hdr_r[idx]
        let mut sg = hdr_g[idx]
        let mut sb = hdr_b[idx]
        for s = 0; s < 3; s = s + 1 {
          let jx = rng.next_f64()
          let jy = rng.next_f64()
          let ndc_x = ((px.to_double() + jx) / width.to_double()) * 2.0 - 1.0
          let ndc_y = 1.0 - ((py.to_double() + jy) / height.to_double()) * 2.0
          let dir = forward.add(right.scale(ndc_x * half_w)).add(up.scale(ndc_y * half_h)).normalize()
          let c = trace_path_tail(
            scene,
            { orig: cam_pos, dir },
            4,
            Vec3::splat(1.0),
            Vec3::zero(),
            rng,
            3,
            stats,
          )
          sr = sr + c.x
          sg = sg + c.y
          sb = sb + c.z
        }
        hdr_r[idx] = sr * 0.25
        hdr_g[idx] = sg * 0.25
        hdr_b[idx] = sb * 0.25
        refined = refined + 1
      }
    }
  }

  // Tonemap into RGBA Buffer
  let buf = @buffer.new(size_hint=total * 4)
  for i = 0; i < total; i = i + 1 {
    buf.write_byte(tonemap_byte(hdr_r[i]))
    buf.write_byte(tonemap_byte(hdr_g[i]))
    buf.write_byte(tonemap_byte(hdr_b[i]))
    buf.write_byte(b'\xff')
  }

  { rgba: buf, stats, refined_pixels: refined }
}
