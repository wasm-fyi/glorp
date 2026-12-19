// Zinke et al. (2008) Dual Scattering Fur + 3D Strand Shadow-Opacity Volume

struct DualScatterTable {
  // Precomputed global forward/backward scatter parameters per longitudinal elevation bin
  bins : Int
  af : Array[Vec3]    // Forward-scattering transmittance albedo a_f(theta_d)
  ab : Array[Vec3]    // Backward-scattering reflectance albedo A_b(theta_d)
  sigma_f2 : Array[Double]
  sigma_b2 : Array[Double]
  delta_b : Array[Double]
}

// Precompute Zinke forward/backward hemispherical integrals from Chiang hair BSDF
fn build_dual_scatter_table(mat : HairMaterial) -> DualScatterTable {
  let bins = 16
  let af : Array[Vec3] = Array::make(bins, Vec3::zero())
  let ab : Array[Vec3] = Array::make(bins, Vec3::zero())
  let sigma_f2 : Array[Double] = Array::make(bins, 0.0)
  let sigma_b2 : Array[Double] = Array::make(bins, 0.0)
  let delta_b : Array[Double] = Array::make(bins, 0.0)

  let n_phi = 16
  let n_theta = 12
  let n_h = 5

  for b = 0; b < bins; b = b + 1 {
    let theta_i = ((b.to_double() + 0.5) / bins.to_double() - 0.5) * (pi * 0.92)
    let wi = Vec3::new(@math.sin(theta_i), @math.cos(theta_i), 0.0)

    let mut sum_f = Vec3::zero()
    let mut sum_b = Vec3::zero()
    let mut w_sf = 0.0
    let mut w_sb = 0.0
    let mut mean_tb = 0.0
    let mut sum_wb = 0.0

    for ih = 0; ih < n_h; ih = ih + 1 {
      let h = ((ih.to_double() + 0.5) / n_h.to_double()) * 1.8 - 0.9
      for it = 0; it < n_theta; it = it + 1 {
        let theta_o = ((it.to_double() + 0.5) / n_theta.to_double() - 0.5) * (pi * 0.92)
        let cos_to = @math.cos(theta_o)
        let sin_to = @math.sin(theta_o)
        let d_theta = pi / n_theta.to_double()
        for ip = 0; ip < n_phi; ip = ip + 1 {
          let phi_o = ((ip.to_double() + 0.5) / n_phi.to_double()) * 2.0 * pi - pi
          let d_phi = 2.0 * pi / n_phi.to_double()
          let wo = Vec3::new(sin_to, cos_to * @math.cos(phi_o), cos_to * @math.sin(phi_o))
          let f = eval_chiang_bsdf(mat, wi, wo, h)
          let solid = cos_to * d_theta * d_phi / n_h.to_double()
          let contrib = f.scale(solid)

          if abs_d(phi_o) < pi * 0.5 {
            // Forward hemisphere
            sum_f = sum_f.add(contrib)
            let lum = contrib.x * 0.3 + contrib.y * 0.5 + contrib.z * 0.2
            w_sf = w_sf + lum * (theta_o - theta_i) * (theta_o - theta_i)
          } else {
            // Backward hemisphere
            sum_b = sum_b.add(contrib)
            let lum = contrib.x * 0.3 + contrib.y * 0.5 + contrib.z * 0.2
            mean_tb = mean_tb + lum * theta_o
            sum_wb = sum_wb + lum
            w_sb = w_sb + lum * (theta_o + theta_i) * (theta_o + theta_i)
          }
        }
      }
    }

    af[b] = Vec3::new(
      clamp_d(sum_f.x, 0.05, 0.96),
      clamp_d(sum_f.y, 0.05, 0.96),
      clamp_d(sum_f.z, 0.05, 0.96),
    )
    ab[b] = Vec3::new(
      clamp_d(sum_b.x, 0.02, 0.90),
      clamp_d(sum_b.y, 0.02, 0.90),
      clamp_d(sum_b.z, 0.02, 0.90),
    )
    sigma_f2[b] = clamp_d(w_sf / max_d(sum_f.y, 1.0e-4), 0.01, 0.35)
    sigma_b2[b] = clamp_d(w_sb / max_d(sum_b.y, 1.0e-4), 0.02, 0.45)
    delta_b[b] = if sum_wb > 1.0e-5 { clamp_d(mean_tb / sum_wb, -0.35, 0.35) } else { 0.0 }
  }

  { bins, af, ab, sigma_f2, sigma_b2, delta_b }
}

// Evaluate Zinke dual-scattering multi-bounce lobe given forward fiber count n_f and back density d_b
fn eval_zinke_dual_scatter(
  tbl : DualScatterTable,
  theta_i : Double,
  theta_o : Double,
  cos_phi : Double,
  n_f : Double,
  d_b : Double,
) -> Vec3 {
  let theta_h = 0.5 * (theta_i + theta_o)
  let theta_d = 0.5 * (theta_o - theta_i)
  let idx_f = clamp_d((theta_d / pi + 0.5) * tbl.bins.to_double(), 0.0, (tbl.bins - 1).to_double() - 1.0e-4)
  let b0 = idx_f.to_int()
  let af_v = tbl.af[b0]
  let ab_v = tbl.ab[b0]
  let sf2 = tbl.sigma_f2[b0]
  let sb2 = tbl.sigma_b2[b0]
  let db = tbl.delta_b[b0]

  // Forward-scattering transmittance T_f = a_f ^ n_f
  let tf = Vec3::new(
    @math.pow(af_v.x, n_f),
    @math.pow(af_v.y, n_f),
    @math.pow(af_v.z, n_f),
  )

  // Local backward scattering Gaussian S_b(theta_h - Delta_b, sigma_b^2 + n_f * sigma_f^2)
  let var_total = max_d(sb2 + n_f * sf2, 0.02)
  let diff_th = theta_h - db
  let g_b = @math.exp(-(diff_th * diff_th) / (2.0 * var_total)) / (sqrt_2pi * var_total.sqrt())

  // Azimuthal forward/backward weighting (Zinke Eq 11)
  let azi = 0.5 + 0.5 * clamp_d(-cos_phi, -1.0, 1.0)
  let global_scatter = tf.mul(ab_v).scale(g_b * (0.35 + 0.65 * azi))
  let local_scatter = ab_v.scale(d_b * 0.25 * g_b)
  global_scatter.add(local_scatter)
}

// Fur strand segment & 3D spatial acceleration + shadow opacity volume
struct FurSegment {
  p0 : Vec3
  p1 : Vec3
  tangent : Vec3
  radius : Double
  strand_t : Double // 0 = root, 1 = tip
  mat_idx : Int
}

struct FurGroom {
  segments : Array[FurSegment]
  grid_res : Int
  grid_min : Vec3
  grid_max : Vec3
  cell_size : Double
  // Spatial acceleration: cell -> list of segment indices
  cells : Array[Array[Int]]
  // Zinke volumetric shadow-opacity density grid (key light & rim light optical depth)
  shadow_key : Array[Double]
  shadow_rim : Array[Double]
}

fn build_fur_groom(key_dir : Vec3, rim_dir : Vec3) -> FurGroom {
  let rng = Rng::new(0xFA12C41A46B5001UL)
  let n_strands = 260
  let segs_per_strand = 5
  let segments : Array[FurSegment] = []

  let body_center = Vec3::new(0.0, 0.0, 0.0)
  let body_r = 0.85

  // Generate curved fur strands combed downward and slightly swirled around a sculpted orb
  for s = 0; s < n_strands; s = s + 1 {
    let t_f = (s.to_double() + 0.5) / n_strands.to_double()
    let y_s = 1.0 - 2.0 * t_f
    let r_xy = max_d(0.0, 1.0 - y_s * y_s).sqrt()
    let phi = 2.3999632297 * s.to_double() + (rng.next_f64() - 0.5) * 0.14
    let n_root = Vec3::new(r_xy * @math.cos(phi), y_s, r_xy * @math.sin(phi)).normalize()

    // Combing tangent direction (downward gravity + subtle azimuthal swirl)
    let swirl = Vec3::new(-n_root.z, -0.85, n_root.x).normalize()
    let mat_idx = if n_root.y > 0.25 { 0 } else if n_root.x > 0.0 { 1 } else { 0 }

    let mut cur = body_center.add(n_root.scale(body_r))
    let strand_len = 0.36 + 0.12 * rng.next_f64()
    let step_len = strand_len / segs_per_strand.to_double()

    for k = 0; k < segs_per_strand; k = k + 1 {
      let st = k.to_double() / segs_per_strand.to_double()
      let bend = st * st * 0.72 + 0.28
      let dir = n_root.scale(1.0 - 0.65 * bend).add(swirl.scale(0.65 * bend)).normalize()
      let nxt = cur.add(dir.scale(step_len))
      let rad = 0.026 * (1.0 - 0.55 * st)
      segments.push({ p0: cur, p1: nxt, tangent: dir, radius: rad, strand_t: st, mat_idx })
      cur = nxt
    }
  }

  // Build 18x18x18 spatial acceleration grid + volumetric opacity field
  let grid_res = 18
  let grid_min = Vec3::new(-1.35, -1.35, -1.35)
  let grid_max = Vec3::new(1.35, 1.35, 1.35)
  let cell_size = (grid_max.x - grid_min.x) / grid_res.to_double()
  let n_cells = grid_res * grid_res * grid_res

  let cells : Array[Array[Int]] = []
  let density : Array[Double] = Array::make(n_cells, 0.0)
  for _c = 0; _c < n_cells; _c = _c + 1 {
    cells.push([])
  }

  let clamp_g = fn(v : Int) -> Int {
    if v < 0 { 0 } else if v >= grid_res { grid_res - 1 } else { v }
  }

  let n_seg = segments.length()
  for i = 0; i < n_seg; i = i + 1 {
    let seg = segments[i]
    let pad = seg.radius + 0.01
    let min_x = clamp_g(@math.floor((min_d(seg.p0.x, seg.p1.x) - pad - grid_min.x) / cell_size).to_int())
    let max_x = clamp_g(@math.floor((max_d(seg.p0.x, seg.p1.x) + pad - grid_min.x) / cell_size).to_int())
    let min_y = clamp_g(@math.floor((min_d(seg.p0.y, seg.p1.y) - pad - grid_min.y) / cell_size).to_int())
    let max_y = clamp_g(@math.floor((max_d(seg.p0.y, seg.p1.y) + pad - grid_min.y) / cell_size).to_int())
    let min_z = clamp_g(@math.floor((min_d(seg.p0.z, seg.p1.z) - pad - grid_min.z) / cell_size).to_int())
    let max_z = clamp_g(@math.floor((max_d(seg.p0.z, seg.p1.z) + pad - grid_min.z) / cell_size).to_int())

    for gz = min_z; gz <= max_z; gz = gz + 1 {
      for gy = min_y; gy <= max_y; gy = gy + 1 {
        for gx = min_x; gx <= max_x; gx = gx + 1 {
          let cidx = (gz * grid_res + gy) * grid_res + gx
          cells[cidx].push(i)
          density[cidx] = density[cidx] + 0.32
        }
      }
    }
  }

  // Raymarch shadow opacity volume toward key & rim lights for every voxel
  let shadow_key : Array[Double] = Array::make(n_cells, 0.0)
  let shadow_rim : Array[Double] = Array::make(n_cells, 0.0)

  let march_opacity = fn(start : Vec3, ldir : Vec3) -> Double {
    let mut nf = 0.0
    for step = 1; step <= 10; step = step + 1 {
      let p = start.add(ldir.scale(step.to_double() * 0.14))
      let gx = @math.floor((p.x - grid_min.x) / cell_size).to_int()
      let gy = @math.floor((p.y - grid_min.y) / cell_size).to_int()
      let gz = @math.floor((p.z - grid_min.z) / cell_size).to_int()
      if gx < 0 || gx >= grid_res || gy < 0 || gy >= grid_res || gz < 0 || gz >= grid_res {
        break
      }
      let cidx = (gz * grid_res + gy) * grid_res + gx
      nf = nf + density[cidx] * 0.45
    }
    nf
  }

  for gz = 0; gz < grid_res; gz = gz + 1 {
    for gy = 0; gy < grid_res; gy = gy + 1 {
      for gx = 0; gx < grid_res; gx = gx + 1 {
        let cidx = (gz * grid_res + gy) * grid_res + gx
        let pos = Vec3::new(
          grid_min.x + (gx.to_double() + 0.5) * cell_size,
          grid_min.y + (gy.to_double() + 0.5) * cell_size,
          grid_min.z + (gz.to_double() + 0.5) * cell_size,
        )
        shadow_key[cidx] = march_opacity(pos, key_dir)
        shadow_rim[cidx] = march_opacity(pos, rim_dir)
      }
    }
  }

  { segments, grid_res, grid_min, grid_max, cell_size, cells, shadow_key, shadow_rim }
}

fn FurGroom::sample_shadow(self : FurGroom, pos : Vec3) -> (Double, Double) {
  let gx = @math.floor((pos.x - self.grid_min.x) / self.cell_size).to_int()
  let gy = @math.floor((pos.y - self.grid_min.y) / self.cell_size).to_int()
  let gz = @math.floor((pos.z - self.grid_min.z) / self.cell_size).to_int()
  if gx < 0 || gx >= self.grid_res || gy < 0 || gy >= self.grid_res || gz < 0 || gz >= self.grid_res {
    return (0.0, 0.0)
  }
  let cidx = (gz * self.grid_res + gy) * self.grid_res + gx
  (self.shadow_key[cidx], self.shadow_rim[cidx])
}
