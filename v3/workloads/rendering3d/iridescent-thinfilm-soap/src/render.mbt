// Showcase Renderer for Soap Bubbles, Oil Slicks & Anodized Thin-Film Coatings

struct ThinFilmOutput {
  rgba : @buffer.Buffer
  bubble_pixels : Int
  oil_pixels : Int
  metal_pixels : Int
  mean_irid_x1000 : Int64
}

fn sample_studio_env(d : Vec3) -> Vec3 {
  let up = clamp_d(d.y * 0.5 + 0.5, 0.0, 1.0)
  let mut col = Vec3::new(0.08, 0.10, 0.14).scale(1.0 - up).add(Vec3::new(0.28, 0.38, 0.56).scale(up))
  let key = Vec3::new(0.55, 0.65, 0.52).normalize()
  let rim = Vec3::new(-0.72, 0.44, -0.53).normalize()
  col = col.add(Vec3::new(4.2, 3.8, 3.2).scale(@math.pow(max_d(0.0, d.dot(key)), 22.0)))
  col = col.add(Vec3::new(1.5, 2.2, 3.4).scale(@math.pow(max_d(0.0, d.dot(rim)), 14.0)))
  col
}

fn render_thinfilm_showcase(width : Int, height : Int) -> ThinFilmOutput {
  let buf = @buffer.new(size_hint=width * height * 4)
  let mut bubble_pixels = 0
  let mut oil_pixels = 0
  let mut metal_pixels = 0
  let mut irid_sum = 0.0

  let cam_pos = Vec3::new(0.0, 1.15, 3.40)
  let cam_target = Vec3::new(0.0, 0.52, 0.0)
  let fwd = cam_target.sub(cam_pos).normalize()
  let right = fwd.cross(Vec3::new(0.0, 1.0, 0.0)).normalize()
  let up = right.cross(fwd).normalize()
  let aspect = width.to_double() / height.to_double()
  let fov_scale = 0.48

  let key_dir = Vec3::new(0.55, 0.65, 0.52).normalize()
  let key_rad = Vec3::new(3.8, 3.5, 3.1)

  // Left: Soap Bubble (n_film=1.34, n_base=1.0), Right: Anodized Titanium (n_film=2.1, n_base=2.5+3.1i)
  let c_soap = Vec3::new(-0.92, 0.72, 0.15)
  let c_ti = Vec3::new(0.92, 0.66, -0.10)
  let r_sp = 0.66

  for py = 0; py < height; py = py + 1 {
    let sy = 1.0 - ((py.to_double() + 0.5) / height.to_double()) * 2.0
    for px = 0; px < width; px = px + 1 {
      let sx = ((px.to_double() + 0.5) / width.to_double()) * 2.0 - 1.0
      let rd = fwd.add(right.scale(sx * aspect * fov_scale)).add(up.scale(sy * fov_scale)).normalize()

      let mut best_t = 30.0
      let mut hit_kind = 0 // 0=sky, 1=soap, 2=anodized, 3=oil floor

      let test_sphere = fn(center : Vec3, rad : Double) -> Double {
        let oc = cam_pos.sub(center)
        let b = oc.dot(rd)
        let c = oc.dot(oc) - rad * rad
        let disc = b * b - c
        if disc > 0.0 {
          let t = -b - disc.sqrt()
          if t > 1.0e-4 { t } else { 1.0e9 }
        } else {
          1.0e9
        }
      }

      let t_soap = test_sphere(c_soap, r_sp)
      if t_soap < best_t { best_t = t_soap; hit_kind = 1 }
      let t_ti = test_sphere(c_ti, r_sp)
      if t_ti < best_t { best_t = t_ti; hit_kind = 2 }

      if rd.y < -1.0e-4 {
        let t_floor = -cam_pos.y / rd.y
        if t_floor > 1.0e-4 && t_floor < best_t {
          best_t = t_floor
          hit_kind = 3
        }
      }

      let col = if hit_kind == 1 {
        bubble_pixels = bubble_pixels + 1
        let pos = cam_pos.add(rd.scale(best_t))
        let n = pos.sub(c_soap).normalize()
        let v = rd.neg()
        let refl_dir = rd.sub(n.scale(2.0 * rd.dot(n))).normalize()
        // Swirling soap film thickness (240 .. 660 nm)
        let thick = 430.0 + 190.0 * @math.sin(n.y * 5.2 + n.x * 3.1) + 45.0 * @math.cos(n.z * 7.0)
        let f_soap = eval_airy_thinfilm(max_d(n.dot(v), 0.05), 1.34, thick, 1.0, 0.0)
        let spec = ggx_specular_brdf(n, v, key_dir, 0.08, 1.34, thick, 1.0, 0.0).mul(key_rad)
        let bg_through = sample_studio_env(rd)
        irid_sum = irid_sum + f_soap.x + f_soap.y + f_soap.z
        bg_through.mul(Vec3::splat(1.0).sub(f_soap)).add(f_soap.mul(sample_studio_env(refl_dir))).add(spec)
      } else if hit_kind == 2 {
        metal_pixels = metal_pixels + 1
        let pos = cam_pos.add(rd.scale(best_t))
        let n = pos.sub(c_ti).normalize()
        let v = rd.neg()
        let refl_dir = rd.sub(n.scale(2.0 * rd.dot(n))).normalize()
        // Anodized oxide film thickness gradient (90 .. 380 nm)
        let thick = 235.0 + 145.0 * n.y + 30.0 * @math.sin(n.x * 6.0)
        let f_ti = eval_airy_thinfilm(max_d(n.dot(v), 0.05), 2.08, thick, 2.55, 3.15)
        let spec = ggx_specular_brdf(n, v, key_dir, 0.22, 2.08, thick, 2.55, 3.15).mul(key_rad)
        irid_sum = irid_sum + f_ti.x + f_ti.y + f_ti.z
        f_ti.mul(sample_studio_env(refl_dir)).add(spec)
      } else if hit_kind == 3 {
        let pos = cam_pos.add(rd.scale(best_t))
        let n = Vec3::new(0.0, 1.0, 0.0)
        let v = rd.neg()
        let refl_dir = rd.sub(n.scale(2.0 * rd.dot(n))).normalize()
        let r_puddle = (pos.x * pos.x + pos.z * pos.z).sqrt()
        if r_puddle < 2.2 {
          oil_pixels = oil_pixels + 1
          // Oil slick on wet dark asphalt (n_oil = 1.48, n_water = 1.333)
          let thick = 340.0 + 260.0 * @math.sin(pos.x * 2.4 + pos.z * 1.9) * @math.cos(r_puddle * 3.0)
          let f_oil = eval_airy_thinfilm(max_d(n.dot(v), 0.05), 1.48, max_d(thick, 60.0), 1.333, 0.0)
          let spec = ggx_specular_brdf(n, v, key_dir, 0.14, 1.48, max_d(thick, 60.0), 1.333, 0.0).mul(key_rad)
          irid_sum = irid_sum + f_oil.x + f_oil.y + f_oil.z
          Vec3::splat(0.06).add(f_oil.mul(sample_studio_env(refl_dir))).add(spec)
        } else {
          Vec3::splat(0.09)
        }
      } else {
        sample_studio_env(rd)
      }

      let aces = fn(x : Double) -> Byte {
        let mapped = clamp_d((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0)
        (@math.pow(mapped, 1.0 / 2.2) * 255.0 + 0.5).to_int().to_byte()
      }
      buf.write_byte(aces(col.x))
      buf.write_byte(aces(col.y))
      buf.write_byte(aces(col.z))
      buf.write_byte(b'\xFF')
    }
  }

  {
    rgba: buf,
    bubble_pixels,
    oil_pixels,
    metal_pixels,
    mean_irid_x1000: (irid_sum * 1000.0).to_int64(),
  }
}
