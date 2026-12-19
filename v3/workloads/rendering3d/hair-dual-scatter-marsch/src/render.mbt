// Fur Raytracer Combining Chiang Hair BSDF & Zinke Dual-Scattering Attenuation

struct FurRenderStats {
  rgba : @buffer.Buffer
  mut strand_hits : Int
  mut body_hits : Int
  mut dual_scatter_evals : Int
  mut total_opacity_x1000 : Int64
}

fn intersect_capsule(ro : Vec3, rd : Vec3, seg : FurSegment, tmax : Double) -> (Bool, Double, Vec3, Double) {
  let ba = seg.p1.sub(seg.p0)
  let oa = ro.sub(seg.p0)
  let baba = ba.dot(ba)
  let bard = ba.dot(rd)
  let baoa = ba.dot(oa)
  let rdoa = rd.dot(oa)
  let oaoa = oa.dot(oa)
  let r2 = seg.radius * seg.radius

  let a = baba - bard * bard
  let b = baba * rdoa - baoa * bard
  let c = baba * oaoa - baoa * baoa - r2 * baba
  let h = b * b - a * c
  if h < 0.0 || a < 1.0e-10 {
    return (false, tmax, Vec3::zero(), 0.0)
  }
  let t = (-b - h.sqrt()) / a
  if t <= 1.0e-4 || t >= tmax {
    return (false, tmax, Vec3::zero(), 0.0)
  }
  let y = baoa + t * bard
  if y < 0.0 || y > baba {
    return (false, tmax, Vec3::zero(), 0.0)
  }
  let hit_p = ro.add(rd.scale(t))
  let axis_p = seg.p0.add(ba.scale(y / baba))
  let n = hit_p.sub(axis_p).normalize()

  // Signed cylinder offset h in [-1, 1] perpendicular to ray & tangent
  let ortho = rd.cross(seg.tangent).normalize()
  let h_off = clamp_d(n.dot(ortho), -0.95, 0.95)
  (true, t, hit_p, h_off)
}

fn render_fur_showcase(width : Int, height : Int) -> FurRenderStats {
  let key_dir = Vec3::new(0.62, 0.58, 0.52).normalize()
  let rim_dir = Vec3::new(-0.70, 0.45, -0.55).normalize()
  let key_rad = Vec3::new(4.2, 3.7, 3.1)
  let rim_rad = Vec3::new(1.8, 2.4, 3.6)

  let mat_auburn = HairMaterial::new(0.28, 0.34, -2.0, 1.55, 0.32, 0.65)
  let mat_golden = HairMaterial::new(0.24, 0.30, -2.0, 1.55, 0.14, 0.22)
  let tbl_auburn = build_dual_scatter_table(mat_auburn)
  let tbl_golden = build_dual_scatter_table(mat_golden)
  let groom = build_fur_groom(key_dir, rim_dir)

  let buf = @buffer.new(size_hint=width * height * 4)
  let stats : FurRenderStats = {
    rgba: buf,
    strand_hits: 0,
    body_hits: 0,
    dual_scatter_evals: 0,
    total_opacity_x1000: 0L,
  }

  let cam_pos = Vec3::new(0.0, 0.25, 2.65)
  let cam_target = Vec3::new(0.0, -0.05, 0.0)
  let fwd = cam_target.sub(cam_pos).normalize()
  let right = fwd.cross(Vec3::new(0.0, 1.0, 0.0)).normalize()
  let up = right.cross(fwd).normalize()
  let aspect = width.to_double() / height.to_double()
  let fov_scale = 0.52

  let mut opacity_acc = 0.0

  for py = 0; py < height; py = py + 1 {
    let sy = 1.0 - ((py.to_double() + 0.5) / height.to_double()) * 2.0
    for px = 0; px < width; px = px + 1 {
      let sx = ((px.to_double() + 0.5) / width.to_double()) * 2.0 - 1.0
      let rd = fwd.add(right.scale(sx * aspect * fov_scale)).add(up.scale(sy * fov_scale)).normalize()

      // Intersect underlying sphere body (r = 0.85)
      let mut best_t = 20.0
      let mut hit_body = false
      let b_oc = cam_pos.dot(rd)
      let c_oc = cam_pos.dot(cam_pos) - 0.85 * 0.85
      let disc = b_oc * b_oc - c_oc
      if disc > 0.0 {
        let t = -b_oc - disc.sqrt()
        if t > 1.0e-4 && t < best_t {
          best_t = t
          hit_body = true
        }
      }

      // March ray through fur grid AABB to test candidate hair strand capsules
      let mut hit_seg_idx = -1
      let mut hit_pos = Vec3::zero()
      let mut hit_h = 0.0

      let inv_x = if abs_d(rd.x) > 1.0e-8 { 1.0 / rd.x } else { 1.0e8 }
      let inv_y = if abs_d(rd.y) > 1.0e-8 { 1.0 / rd.y } else { 1.0e8 }
      let inv_z = if abs_d(rd.z) > 1.0e-8 { 1.0 / rd.z } else { 1.0e8 }
      let tx1 = (groom.grid_min.x - cam_pos.x) * inv_x
      let tx2 = (groom.grid_max.x - cam_pos.x) * inv_x
      let ty1 = (groom.grid_min.y - cam_pos.y) * inv_y
      let ty2 = (groom.grid_max.y - cam_pos.y) * inv_y
      let tz1 = (groom.grid_min.z - cam_pos.z) * inv_z
      let tz2 = (groom.grid_max.z - cam_pos.z) * inv_z
      let t_enter = max_d(0.0, max_d(max_d(min_d(tx1, tx2), min_d(ty1, ty2)), min_d(tz1, tz2)))
      let t_exit = min_d(best_t, min_d(min_d(max_d(tx1, tx2), max_d(ty1, ty2)), max_d(tz1, tz2)))

      if t_exit > t_enter {
        let steps = 28
        let dt = (t_exit - t_enter) / steps.to_double()
        let mut last_cell = -1
        for st = 0; st < steps; st = st + 1 {
          let t_cur = t_enter + (st.to_double() + 0.5) * dt
          if t_cur >= best_t {
            break
          }
          let p = cam_pos.add(rd.scale(t_cur))
          let gx = @math.floor((p.x - groom.grid_min.x) / groom.cell_size).to_int()
          let gy = @math.floor((p.y - groom.grid_min.y) / groom.cell_size).to_int()
          let gz = @math.floor((p.z - groom.grid_min.z) / groom.cell_size).to_int()
          if gx >= 0 && gx < groom.grid_res && gy >= 0 && gy < groom.grid_res && gz >= 0 && gz < groom.grid_res {
            let cidx = (gz * groom.grid_res + gy) * groom.grid_res + gx
            if cidx != last_cell {
              last_cell = cidx
              let cand = groom.cells[cidx]
              let nc = cand.length()
              for ci = 0; ci < nc; ci = ci + 1 {
                let sidx = cand[ci]
                let (ok, t_hit, hp, hh) = intersect_capsule(cam_pos, rd, groom.segments[sidx], best_t)
                if ok {
                  best_t = t_hit
                  hit_seg_idx = sidx
                  hit_pos = hp
                  hit_h = hh
                  hit_body = false
                }
              }
            }
          }
        }
      }

      let col = if hit_seg_idx >= 0 {
        stats.strand_hits = stats.strand_hits + 1
        let seg = groom.segments[hit_seg_idx]
        let mat = if seg.mat_idx == 0 { mat_auburn } else { mat_golden }
        let tbl = if seg.mat_idx == 0 { tbl_auburn } else { tbl_golden }

        // Build local hair frame (U = tangent, V = normal-like, W = binormal)
        let u_ax = seg.tangent
        let v_ax = u_ax.cross(rd.neg()).normalize()
        let w_ax = u_ax.cross(v_ax).normalize()
        let to_hair = fn(d : Vec3) -> Vec3 {
          Vec3::new(d.dot(u_ax), d.dot(v_ax), d.dot(w_ax)).normalize()
        }

        let wo_l = to_hair(rd.neg())
        let wi_key_l = to_hair(key_dir)
        let wi_rim_l = to_hair(rim_dir)

        // Direct Chiang R/TT/TRT single-scattering
        let f_key = eval_chiang_bsdf(mat, wi_key_l, wo_l, hit_h)
        let f_rim = eval_chiang_bsdf(mat, wi_rim_l, wo_l, hit_h)

        // Zinke dual-scattering forward/backward attenuation using volumetric shadow opacity
        let (nf_key, nf_rim) = groom.sample_shadow(hit_pos)
        opacity_acc = opacity_acc + nf_key + nf_rim
        stats.dual_scatter_evals = stats.dual_scatter_evals + 2

        let theta_o = @math.asin(clamp_d(wo_l.x, -0.99, 0.99))
        let theta_k = @math.asin(clamp_d(wi_key_l.x, -0.99, 0.99))
        let theta_r = @math.asin(clamp_d(wi_rim_l.x, -0.99, 0.99))
        let cos_phi_k = clamp_d(wi_key_l.y * wo_l.y + wi_key_l.z * wo_l.z, -1.0, 1.0)
        let cos_phi_r = clamp_d(wi_rim_l.y * wo_l.y + wi_rim_l.z * wo_l.z, -1.0, 1.0)

        let trans_key = @math.exp(-nf_key * 0.55)
        let trans_rim = @math.exp(-nf_rim * 0.55)
        let dual_key = eval_zinke_dual_scatter(tbl, theta_k, theta_o, cos_phi_k, nf_key, 0.45)
        let dual_rim = eval_zinke_dual_scatter(tbl, theta_r, theta_o, cos_phi_r, nf_rim, 0.45)

        let c_key = f_key.scale(trans_key).add(dual_key).mul(key_rad)
        let c_rim = f_rim.scale(trans_rim).add(dual_rim).mul(rim_rad)
        let root_ao = 0.45 + 0.55 * seg.strand_t
        c_key.add(c_rim).add(Vec3::new(0.06, 0.04, 0.03)).scale(root_ao)
      } else if hit_body {
        stats.body_hits = stats.body_hits + 1
        let pos = cam_pos.add(rd.scale(best_t))
        let n = pos.normalize()
        let (nf_key, _) = groom.sample_shadow(pos)
        let shadow = @math.exp(-nf_key * 0.75)
        let ndl = max_d(0.06, n.dot(key_dir))
        Vec3::new(0.28, 0.16, 0.10).scale(ndl * shadow * 1.4 + 0.08)
      } else {
        // Subtle studio backdrop
        let grad = clamp_d(rd.y * 0.5 + 0.5, 0.0, 1.0)
        Vec3::new(0.06, 0.07, 0.10).scale(1.0 - grad).add(Vec3::new(0.16, 0.19, 0.25).scale(grad))
      }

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

  stats.total_opacity_x1000 = (opacity_acc * 1000.0).to_int64()
  stats
}
