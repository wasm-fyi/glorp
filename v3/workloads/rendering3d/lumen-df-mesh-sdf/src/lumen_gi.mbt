// Lumen Global SDF Clipmap, Surface-Cache Radiosity Update & Final Gather Tracer

struct LumenStats {
  mut mesh_sdf_steps : Int
  mut global_sdf_steps : Int
  mut surface_card_lookups : Int
  mut soft_shadow_evals : Int
  mut gi_rays_traced : Int
  mut mean_card_luma_x1000 : Int64
}

struct LumenScene {
  assets : Array[MeshSdfAsset]
  instances : Array[MeshInstance]
  global_sdf : GlobalSdfClipmap
  sun_dir : Vec3
  sun_rad : Vec3
  stats : LumenStats
}

// Room enclosure SDF (floor + colored back/left/right gallery walls)
fn eval_room_sdf(p : Vec3) -> (Double, Vec3, Vec3) {
  let d_floor = p.y
  let d_back = p.z + 3.6
  let d_left = p.x + 3.8
  let d_right = 3.8 - p.x

  let mut d = d_floor
  let mut alb = Vec3::new(0.68, 0.66, 0.62)
  let mut emit = Vec3::zero()
  if d_back < d {
    d = d_back
    alb = Vec3::new(0.72, 0.70, 0.66)
  }
  if d_left < d {
    d = d_left
    alb = Vec3::new(0.82, 0.20, 0.16) // Red bounce wall
  }
  if d_right < d {
    d = d_right
    alb = Vec3::new(0.16, 0.66, 0.58) // Teal bounce wall
  }
  // Emissive warm architectural light panel on upper left wall
  if abs_d(p.x + 3.8) < 0.15 && p.y > 1.8 && p.y < 2.8 && abs_d(p.z) < 1.1 {
    emit = Vec3::new(6.5, 4.2, 2.0)
  }
  (d, alb, emit)
}

fn eval_room_normal(p : Vec3) -> Vec3 {
  let e = 0.01
  let (dxp, _, _) = eval_room_sdf(Vec3::new(p.x + e, p.y, p.z))
  let (dxn, _, _) = eval_room_sdf(Vec3::new(p.x - e, p.y, p.z))
  let (dyp, _, _) = eval_room_sdf(Vec3::new(p.x, p.y + e, p.z))
  let (dy_n, _, _) = eval_room_sdf(Vec3::new(p.x, p.y - e, p.z))
  let (dzp, _, _) = eval_room_sdf(Vec3::new(p.x, p.y, p.z + e))
  let (dzn, _, _) = eval_room_sdf(Vec3::new(p.x, p.y, p.z - e))
  Vec3::new(dxp - dxn, dyp - dy_n, dzp - dzn).normalize()
}

fn build_global_sdf_clipmap(assets : Array[MeshSdfAsset], instances : Array[MeshInstance]) -> GlobalSdfClipmap {
  let rx = 20
  let ry = 14
  let rz = 20
  let bmin = Vec3::new(-4.0, -0.2, -3.8)
  let bmax = Vec3::new(4.0, 3.8, 3.4)
  let voxel_size = (bmax.x - bmin.x) / rx.to_double()
  let n = rx * ry * rz
  let sdf : Array[Double] = Array::make(n, 10.0)
  let ni = instances.length()

  for z = 0; z < rz; z = z + 1 {
    let wz = bmin.z + (z.to_double() + 0.5) * voxel_size
    for y = 0; y < ry; y = y + 1 {
      let wy = bmin.y + (y.to_double() + 0.5) * voxel_size
      for x = 0; x < rx; x = x + 1 {
        let wx = bmin.x + (x.to_double() + 0.5) * voxel_size
        let wp = Vec3::new(wx, wy, wz)
        let (d0, _, _) = eval_room_sdf(wp)
        let mut d = d0

        for i = 0; i < ni; i = i + 1 {
          let inst = instances[i]
          let lp = inst.xf.world_to_local_point(wp)
          let asset = assets[inst.asset_id]
          let h = asset.local_half
          if abs_d(lp.x) < h && abs_d(lp.y) < h && abs_d(lp.z) < h {
            let ld = asset.sample_sdf(lp) * inst.xf.scale
            if ld < d { d = ld }
          } else {
            // Conservative distance to bounding cube
            let qx = max_d(0.0, abs_d(lp.x) - h)
            let qy = max_d(0.0, abs_d(lp.y) - h)
            let qz = max_d(0.0, abs_d(lp.z) - h)
            let bd = (qx * qx + qy * qy + qz * qz).sqrt() * inst.xf.scale + 0.05
            if bd < d { d = bd }
          }
        }
        sdf[(z * ry + y) * rx + x] = d
      }
    }
  }

  { res_x: rx, res_y: ry, res_z: rz, bmin, bmax, voxel_size, sdf }
}

fn GlobalSdfClipmap::sample(self : GlobalSdfClipmap, p : Vec3) -> Double {
  let fx = (p.x - self.bmin.x) / self.voxel_size - 0.5
  let fy = (p.y - self.bmin.y) / self.voxel_size - 0.5
  let fz = (p.z - self.bmin.z) / self.voxel_size - 0.5
  let clamp_i = fn(v : Int, mx : Int) -> Int {
    if v < 0 { 0 } else if v >= mx { mx - 1 } else { v }
  }
  let ix = clamp_i(@math.floor(fx).to_int(), self.res_x)
  let iy = clamp_i(@math.floor(fy).to_int(), self.res_y)
  let iz = clamp_i(@math.floor(fz).to_int(), self.res_z)
  self.sdf[(iz * self.res_y + iy) * self.res_x + ix]
}

fn build_lumen_scene() -> LumenScene {
  let assets = [
    bake_mesh_sdf_asset(0),
    bake_mesh_sdf_asset(1),
    bake_mesh_sdf_asset(2),
  ]

  let specs : Array[(Int, Vec3, Double, Double, Vec3, Vec3)] = [
    (0, Vec3::new(-1.85, 0.88, -1.65),  0.28, 1.00, Vec3::new(0.84, 0.80, 0.74), Vec3::zero()),
    (0, Vec3::new( 1.85, 0.88, -1.65), -0.28, 1.00, Vec3::new(0.82, 0.78, 0.72), Vec3::zero()),
    (1, Vec3::new( 0.00, 1.10, -0.35),  0.42, 0.95, Vec3::new(0.92, 0.68, 0.28), Vec3::zero()),
    (2, Vec3::new(-2.45, 0.75,  0.45),  0.52, 0.82, Vec3::new(0.56, 0.62, 0.70), Vec3::new(1.5, 4.8, 7.2)),
    (2, Vec3::new( 2.45, 0.75,  0.45), -0.52, 0.82, Vec3::new(0.68, 0.56, 0.48), Vec3::new(6.8, 3.2, 1.2)),
    (1, Vec3::new(-1.15, 0.48,  1.05), -0.60, 0.58, Vec3::new(0.28, 0.68, 0.86), Vec3::zero()),
    (1, Vec3::new( 1.20, 0.48,  1.05),  0.60, 0.58, Vec3::new(0.86, 0.34, 0.28), Vec3::zero()),
    (2, Vec3::new( 0.00, 0.68, -2.55),  0.00, 0.75, Vec3::new(0.76, 0.74, 0.70), Vec3::new(4.2, 5.2, 6.4)),
  ]

  let instances : Array[MeshInstance] = []
  let ns = specs.length()
  for i = 0; i < ns; i = i + 1 {
    let (aid, pos, yaw, sc, alb, emit) = specs[i]
    let xf = RigidTransform::new(pos, yaw, sc)
    let r = assets[aid].local_half * sc * 1.42
    let cards = capture_surface_cards(assets[aid], aid, alb, emit)
    instances.push({
      asset_id: aid,
      xf,
      world_bmin: pos.sub(Vec3::splat(r)),
      world_bmax: pos.add(Vec3::splat(r)),
      base_albedo: alb,
      accent_emission: emit,
      cards,
    })
  }

  let global_sdf = build_global_sdf_clipmap(assets, instances)
  {
    assets,
    instances,
    global_sdf,
    sun_dir: Vec3::new(0.45, 0.80, 0.40).normalize(),
    sun_rad: Vec3::new(4.8, 4.4, 3.7),
    stats: {
      mesh_sdf_steps: 0,
      global_sdf_steps: 0,
      surface_card_lookups: 0,
      soft_shadow_evals: 0,
      gi_rays_traced: 0,
      mean_card_luma_x1000: 0L,
    },
  }
}

fn intersect_aabb_span(ro : Vec3, rd : Vec3, bmin : Vec3, bmax : Vec3, tmax : Double) -> (Bool, Double, Double) {
  let inv_x = if abs_d(rd.x) > 1.0e-8 { 1.0 / rd.x } else { 1.0e8 }
  let inv_y = if abs_d(rd.y) > 1.0e-8 { 1.0 / rd.y } else { 1.0e8 }
  let inv_z = if abs_d(rd.z) > 1.0e-8 { 1.0 / rd.z } else { 1.0e8 }
  let tx1 = (bmin.x - ro.x) * inv_x
  let tx2 = (bmax.x - ro.x) * inv_x
  let ty1 = (bmin.y - ro.y) * inv_y
  let ty2 = (bmax.y - ro.y) * inv_y
  let tz1 = (bmin.z - ro.z) * inv_z
  let tz2 = (bmax.z - ro.z) * inv_z
  let t0 = max_d(0.0, max_d(max_d(min_d(tx1, tx2), min_d(ty1, ty2)), min_d(tz1, tz2)))
  let t1 = min_d(tmax, min_d(min_d(max_d(tx1, tx2), max_d(ty1, ty2)), max_d(tz1, tz2)))
  (t1 > t0 + 1.0e-4, t0, t1)
}

// Raymarch per-instance Mesh SDFs + room SDF
fn LumenScene::trace_mesh_sdf(self : LumenScene, ro : Vec3, rd : Vec3, tmax : Double) -> (Bool, Double, Vec3, Vec3, Int, Vec3, Vec3) {
  let mut best_t = tmax
  let mut hit = false
  let mut hit_pos = Vec3::zero()
  let mut hit_n = Vec3::new(0.0, 1.0, 0.0)
  let mut hit_inst = -1
  let mut hit_alb = Vec3::zero()
  let mut hit_emit = Vec3::zero()

  // Test rigid-mesh SDF instances
  let ni = self.instances.length()
  for i = 0; i < ni; i = i + 1 {
    let inst = self.instances[i]
    let (ok, t0, t1) = intersect_aabb_span(ro, rd, inst.world_bmin, inst.world_bmax, best_t)
    if !ok { continue }
    let asset = self.assets[inst.asset_id]
    let mut t = t0
    for _s = 0; _s < 28; _s = _s + 1 {
      self.stats.mesh_sdf_steps = self.stats.mesh_sdf_steps + 1
      let wp = ro.add(rd.scale(t))
      let lp = inst.xf.world_to_local_point(wp)
      let d = asset.sample_sdf(lp) * inst.xf.scale
      if d < 0.012 {
        best_t = t
        hit = true
        hit_pos = wp
        hit_n = inst.xf.local_to_world_dir(asset.sample_normal(lp))
        hit_inst = i
        hit_alb = inst.base_albedo
        hit_emit = inst.accent_emission
        break
      }
      t = t + max_d(d, 0.018)
      if t > t1 || t >= best_t { break }
    }
  }

  // Test room enclosure SDF
  let mut t = 0.04
  for _s = 0; _s < 32; _s = _s + 1 {
    if t >= best_t { break }
    self.stats.global_sdf_steps = self.stats.global_sdf_steps + 1
    let wp = ro.add(rd.scale(t))
    let (d, alb, emit) = eval_room_sdf(wp)
    if d < 0.015 {
      best_t = t
      hit = true
      hit_pos = wp
      hit_n = eval_room_normal(wp)
      hit_inst = -1
      hit_alb = alb
      hit_emit = emit
      break
    }
    t = t + max_d(d, 0.03)
  }

  (hit, best_t, hit_pos, hit_n, hit_inst, hit_alb, hit_emit)
}

// Lumen Global SDF soft-shadow cone march
fn LumenScene::sdf_soft_shadow(self : LumenScene, pos : Vec3, normal : Vec3, ldir : Vec3, max_d_val : Double) -> Double {
  self.stats.soft_shadow_evals = self.stats.soft_shadow_evals + 1
  let ro = pos.add(normal.scale(0.05))
  let mut res = 1.0
  let mut t = 0.08
  for _s = 0; _s < 18; _s = _s + 1 {
    if t >= max_d_val { break }
    self.stats.global_sdf_steps = self.stats.global_sdf_steps + 1
    let d = self.global_sdf.sample(ro.add(ldir.scale(t)))
    if d < 0.015 {
      return 0.0
    }
    res = min_d(res, 6.0 * d / t)
    t = t + clamp_d(d, 0.08, 0.45)
  }
  clamp_d(res, 0.0, 1.0)
}

// Update Lumen surface-cache card atlases: direct lighting + 1-bounce card-to-card radiosity
fn LumenScene::update_surface_cards(self : LumenScene) -> Unit {
  let ni = self.instances.length()
  let rng = Rng::new(0x101E4DF5DFCA2D11UL)

  // Pass 1: Direct sun + SDF soft shadow + emissive into surface cards
  for i = 0; i < ni; i = i + 1 {
    let inst = self.instances[i]
    for f = 0; f < 6; f = f + 1 {
      let card = inst.cards[f]
      let nt = card_res * card_res
      for t = 0; t < nt; t = t + 1 {
        if !card.valid[t] { continue }
        let wp = inst.xf.local_to_world_point(card.pos_local[t])
        let wn = inst.xf.local_to_world_dir(card.normal_local[t])
        let ndl = max_d(0.0, wn.dot(self.sun_dir))
        let sh = if ndl > 0.0 { self.sdf_soft_shadow(wp, wn, self.sun_dir, 6.0) } else { 0.0 }
        let direct = card.albedo[t].mul(self.sun_rad).scale(ndl * sh * 0.318309886)
        let sky_fill = card.albedo[t].mul(Vec3::new(0.18, 0.24, 0.34)).scale(0.5 + 0.5 * wn.y)
        card.radiance[t] = card.emission[t].add(direct).add(sky_fill)
      }
    }
  }

  // Pass 2: Radiosity multi-bounce between surface cards via Mesh-DF traces
  let mut card_luma_sum = 0.0
  let mut card_texels = 0
  for i = 0; i < ni; i = i + 1 {
    let inst = self.instances[i]
    for f = 0; f < 6; f = f + 1 {
      let card = inst.cards[f]
      let nt = card_res * card_res
      for t = 0; t < nt; t = t + 1 {
        if !card.valid[t] { continue }
        let wp = inst.xf.local_to_world_point(card.pos_local[t])
        let wn = inst.xf.local_to_world_dir(card.normal_local[t])
        let gi_dir = cosine_hemisphere(wn, rng.next_f64(), rng.next_f64())
        self.stats.gi_rays_traced = self.stats.gi_rays_traced + 1
        let (ok, _, hp, hn, hinst, halb, hemit) = self.trace_mesh_sdf(wp.add(wn.scale(0.04)), gi_dir, 7.0)
        if ok {
          let rad = if hinst >= 0 {
            self.stats.surface_card_lookups = self.stats.surface_card_lookups + 1
            let hit_asset = self.assets[self.instances[hinst].asset_id]
            self.instances[hinst].sample_surface_card(hp, hn, hit_asset.local_half)
          } else {
            let ndl = max_d(0.0, hn.dot(self.sun_dir))
            hemit.add(halb.mul(self.sun_rad).scale(ndl * 0.22)).add(halb.scale(0.14))
          }
          card.radiance[t] = card.radiance[t].add(card.albedo[t].mul(rad).scale(0.65))
        }
        card_luma_sum = card_luma_sum + (card.radiance[t].x * 0.2126 + card.radiance[t].y * 0.7152 + card.radiance[t].z * 0.0722)
        card_texels = card_texels + 1
      }
    }
  }
  self.stats.mean_card_luma_x1000 = (card_luma_sum / max_d(card_texels.to_double(), 1.0) * 1000.0).to_int64()
}

fn render_lumen_frame(width : Int, height : Int) -> (@buffer.Buffer, LumenScene) {
  let scene = build_lumen_scene()
  scene.update_surface_cards()

  let buf = @buffer.new(size_hint=width * height * 4)
  let rng = Rng::new(0x101E4A5311CA2D00UL)

  let cam_pos = Vec3::new(0.0, 2.10, 4.35)
  let cam_target = Vec3::new(0.0, 0.85, -0.85)
  let fwd = cam_target.sub(cam_pos).normalize()
  let right = fwd.cross(Vec3::new(0.0, 1.0, 0.0)).normalize()
  let up = right.cross(fwd).normalize()
  let aspect = width.to_double() / height.to_double()
  let fov_scale = 0.56

  let gi_rays = 4

  for py = 0; py < height; py = py + 1 {
    let sy = 1.0 - ((py.to_double() + 0.5) / height.to_double()) * 2.0
    for px = 0; px < width; px = px + 1 {
      let sx = ((px.to_double() + 0.5) / width.to_double()) * 2.0 - 1.0
      let rd = fwd.add(right.scale(sx * aspect * fov_scale)).add(up.scale(sy * fov_scale)).normalize()

      let (ok, _, hp, hn, hinst, halb, hemit) = scene.trace_mesh_sdf(cam_pos, rd, 18.0)
      let col = if !ok {
        let up_t = clamp_d(rd.y * 0.5 + 0.5, 0.0, 1.0)
        Vec3::new(0.18, 0.24, 0.34).scale(1.0 - up_t).add(Vec3::new(0.42, 0.62, 0.92).scale(up_t))
      } else {
        let ndl = max_d(0.0, hn.dot(scene.sun_dir))
        let sh = if ndl > 0.0 { scene.sdf_soft_shadow(hp, hn, scene.sun_dir, 8.0) } else { 0.0 }
        let direct = hemit.add(halb.mul(scene.sun_rad).scale(ndl * sh * 0.318309886))

        // Lumen Final Gather: trace hemisphere GI rays and sample surface-cache cards
        let mut gi_acc = Vec3::zero()
        for g = 0; g < gi_rays; g = g + 1 {
          let u1 = (g.to_double() + rng.next_f64()) / gi_rays.to_double()
          let u2 = rng.next_f64()
          let gdir = cosine_hemisphere(hn, u1, u2)
          scene.stats.gi_rays_traced = scene.stats.gi_rays_traced + 1
          let (gok, _, ghp, ghn, ghinst, ghalb, ghemit) = scene.trace_mesh_sdf(hp.add(hn.scale(0.04)), gdir, 8.0)
          if gok {
            let rad = if ghinst >= 0 {
              scene.stats.surface_card_lookups = scene.stats.surface_card_lookups + 1
              let ha = scene.assets[scene.instances[ghinst].asset_id]
              scene.instances[ghinst].sample_surface_card(ghp, ghn, ha.local_half)
            } else {
              let gndl = max_d(0.0, ghn.dot(scene.sun_dir))
              let gsh = if gndl > 0.0 { scene.sdf_soft_shadow(ghp, ghn, scene.sun_dir, 6.0) } else { 0.0 }
              ghemit.add(ghalb.mul(scene.sun_rad).scale(gndl * gsh * 0.318309886)).add(ghalb.scale(0.12))
            }
            gi_acc = gi_acc.add(rad)
          } else {
            gi_acc = gi_acc.add(Vec3::new(0.28, 0.42, 0.65))
          }
        }
        let indirect = halb.mul(gi_acc.scale(1.0 / gi_rays.to_double()))
        let _ = hinst
        direct.add(indirect)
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

  (buf, scene)
}
