// Per-Mesh 3D SDF Bricks, Surface-Cache Cards & Global Clipmap SDF

let sdf_res : Int = 16
let card_res : Int = 8

struct MeshSdfAsset {
  local_half : Double // Local domain [-local_half, +local_half]^3
  voxel_size : Double
  sdf : Array[Double] // 16x16x16 distance brick
}

struct SurfaceCard {
  // 8x8 texels per axis-aligned card face (+X, -X, +Y, -Y, +Z, -Z)
  valid : Array[Bool]
  pos_local : Array[Vec3]
  normal_local : Array[Vec3]
  albedo : Array[Vec3]
  emission : Array[Vec3]
  radiance : Array[Vec3] // Direct + bounced irradiance stored in card atlas
}

struct MeshInstance {
  asset_id : Int
  xf : RigidTransform
  world_bmin : Vec3
  world_bmax : Vec3
  base_albedo : Vec3
  accent_emission : Vec3
  cards : Array[SurfaceCard] // 6 orthogonal surface cards
}

struct GlobalSdfClipmap {
  res_x : Int
  res_y : Int
  res_z : Int
  bmin : Vec3
  bmax : Vec3
  voxel_size : Double
  sdf : Array[Double]
}

fn eval_asset_analytic(asset_id : Int, p : Vec3) -> Double {
  if asset_id == 0 {
    // Carved Roman Archway / Column Portal
    let outer = sdf_box(p, Vec3::new(0.82, 0.88, 0.42))
    let cutout = sdf_cylinder_z(Vec3::new(p.x, p.y + 0.15, p.z), 0.44, 0.60)
    let base_cut = sdf_box(Vec3::new(p.x, p.y + 0.45, p.z), Vec3::new(0.44, 0.46, 0.60))
    max_d(outer, -min_d(cutout, base_cut))
  } else if asset_id == 1 {
    // Sculptural Double-Ring Torus Emblem
    let t1 = sdf_torus(p, 0.56, 0.20)
    let p_rot = Vec3::new(p.x, p.z, -p.y)
    let t2 = sdf_torus(p_rot, 0.42, 0.14)
    min_d(t1, t2)
  } else {
    // Stepped Monolith with recessed central channel
    let col = sdf_box(p, Vec3::new(0.48, 0.90, 0.48))
    let plinth = sdf_box(Vec3::new(p.x, p.y + 0.72, p.z), Vec3::new(0.72, 0.18, 0.72))
    let groove = sdf_box(Vec3::new(p.x, p.y - 0.10, p.z - 0.42), Vec3::new(0.18, 0.55, 0.16))
    max_d(min_d(col, plinth), -groove)
  }
}

fn bake_mesh_sdf_asset(asset_id : Int) -> MeshSdfAsset {
  let local_half = 1.05
  let voxel_size = (2.0 * local_half) / sdf_res.to_double()
  let n = sdf_res * sdf_res * sdf_res
  let sdf : Array[Double] = Array::make(n, 0.0)

  for z = 0; z < sdf_res; z = z + 1 {
    let pz = -local_half + (z.to_double() + 0.5) * voxel_size
    for y = 0; y < sdf_res; y = y + 1 {
      let py = -local_half + (y.to_double() + 0.5) * voxel_size
      for x = 0; x < sdf_res; x = x + 1 {
        let px = -local_half + (x.to_double() + 0.5) * voxel_size
        sdf[(z * sdf_res + y) * sdf_res + x] = eval_asset_analytic(asset_id, Vec3::new(px, py, pz))
      }
    }
  }
  { local_half, voxel_size, sdf }
}

fn MeshSdfAsset::sample_sdf(self : MeshSdfAsset, p : Vec3) -> Double {
  let fx = (p.x + self.local_half) / self.voxel_size - 0.5
  let fy = (p.y + self.local_half) / self.voxel_size - 0.5
  let fz = (p.z + self.local_half) / self.voxel_size - 0.5
  let max_c = sdf_res - 1
  let clamp_i = fn(v : Int) -> Int {
    if v < 0 { 0 } else if v > max_c { max_c } else { v }
  }

  let ix = @math.floor(fx).to_int()
  let iy = @math.floor(fy).to_int()
  let iz = @math.floor(fz).to_int()
  let tx = clamp_d(fx - ix.to_double(), 0.0, 1.0)
  let ty = clamp_d(fy - iy.to_double(), 0.0, 1.0)
  let tz = clamp_d(fz - iz.to_double(), 0.0, 1.0)

  let x0 = clamp_i(ix); let x1 = clamp_i(ix + 1)
  let y0 = clamp_i(iy); let y1 = clamp_i(iy + 1)
  let z0 = clamp_i(iz); let z1 = clamp_i(iz + 1)
  let r = sdf_res

  let d000 = self.sdf[(z0 * r + y0) * r + x0]
  let d100 = self.sdf[(z0 * r + y0) * r + x1]
  let d010 = self.sdf[(z0 * r + y1) * r + x0]
  let d110 = self.sdf[(z0 * r + y1) * r + x1]
  let d001 = self.sdf[(z1 * r + y0) * r + x0]
  let d101 = self.sdf[(z1 * r + y0) * r + x1]
  let d011 = self.sdf[(z1 * r + y1) * r + x0]
  let d111 = self.sdf[(z1 * r + y1) * r + x1]

  let x00 = d000 * (1.0 - tx) + d100 * tx
  let x10 = d010 * (1.0 - tx) + d110 * tx
  let x01 = d001 * (1.0 - tx) + d101 * tx
  let x11 = d011 * (1.0 - tx) + d111 * tx
  let y0v = x00 * (1.0 - ty) + x10 * ty
  let y1v = x01 * (1.0 - ty) + x11 * ty
  y0v * (1.0 - tz) + y1v * tz
}

fn MeshSdfAsset::sample_normal(self : MeshSdfAsset, p : Vec3) -> Vec3 {
  let e = self.voxel_size * 0.65
  let dx = self.sample_sdf(Vec3::new(p.x + e, p.y, p.z)) - self.sample_sdf(Vec3::new(p.x - e, p.y, p.z))
  let dy = self.sample_sdf(Vec3::new(p.x, p.y + e, p.z)) - self.sample_sdf(Vec3::new(p.x, p.y - e, p.z))
  let dz = self.sample_sdf(Vec3::new(p.x, p.y, p.z + e)) - self.sample_sdf(Vec3::new(p.x, p.y, p.z - e))
  Vec3::new(dx, dy, dz).normalize()
}

// Capture 6 orthogonal surface-cache cards (orthographic depth-peel projection into Mesh SDF)
fn capture_surface_cards(asset : MeshSdfAsset, asset_id : Int, base_alb : Vec3, accent_emit : Vec3) -> Array[SurfaceCard] {
  let cards : Array[SurfaceCard] = []
  let dirs = [
    Vec3::new( 1.0,  0.0,  0.0), // 0: +X
    Vec3::new(-1.0,  0.0,  0.0), // 1: -X
    Vec3::new( 0.0,  1.0,  0.0), // 2: +Y
    Vec3::new( 0.0, -1.0,  0.0), // 3: -Y
    Vec3::new( 0.0,  0.0,  1.0), // 4: +Z
    Vec3::new( 0.0,  0.0, -1.0), // 5: -Z
  ]
  let u_axes = [
    Vec3::new(0.0, 0.0, -1.0),
    Vec3::new(0.0, 0.0,  1.0),
    Vec3::new(1.0, 0.0,  0.0),
    Vec3::new(1.0, 0.0,  0.0),
    Vec3::new(1.0, 0.0,  0.0),
    Vec3::new(-1.0, 0.0, 0.0),
  ]
  let v_axes = [
    Vec3::new(0.0, 1.0, 0.0),
    Vec3::new(0.0, 1.0, 0.0),
    Vec3::new(0.0, 0.0, -1.0),
    Vec3::new(0.0, 0.0,  1.0),
    Vec3::new(0.0, 1.0, 0.0),
    Vec3::new(0.0, 1.0, 0.0),
  ]

  let n_tex = card_res * card_res
  let span = asset.local_half * 0.96

  for face = 0; face < 6; face = face + 1 {
    let valid : Array[Bool] = Array::make(n_tex, false)
    let pos_local : Array[Vec3] = Array::make(n_tex, Vec3::zero())
    let normal_local : Array[Vec3] = Array::make(n_tex, Vec3::zero())
    let albedo : Array[Vec3] = Array::make(n_tex, base_alb)
    let emission : Array[Vec3] = Array::make(n_tex, Vec3::zero())
    let radiance : Array[Vec3] = Array::make(n_tex, Vec3::zero())

    let ray_dir = dirs[face].neg()
    let u_ax = u_axes[face]
    let v_ax = v_axes[face]

    for ty = 0; ty < card_res; ty = ty + 1 {
      let vc = ((ty.to_double() + 0.5) / card_res.to_double() * 2.0 - 1.0) * span
      for tx = 0; tx < card_res; tx = tx + 1 {
        let uc = ((tx.to_double() + 0.5) / card_res.to_double() * 2.0 - 1.0) * span
        let ro = dirs[face].scale(asset.local_half).add(u_ax.scale(uc)).add(v_ax.scale(vc))
        let mut t = 0.0
        for _step = 0; _step < 24; _step = _step + 1 {
          let p = ro.add(ray_dir.scale(t))
          let d = asset.sample_sdf(p)
          if d < 0.015 {
            let tidx = ty * card_res + tx
            valid[tidx] = true
            pos_local[tidx] = p
            normal_local[tidx] = asset.sample_normal(p)
            // Emissive accent strip on monolith groove or archway keystone
            if asset_id == 2 && p.z > 0.25 && abs_d(p.x) < 0.22 {
              emission[tidx] = accent_emit
            }
            break
          }
          t = t + max_d(d, 0.02)
          if t > 2.0 * asset.local_half {
            break
          }
        }
      }
    }

    cards.push({ valid, pos_local, normal_local, albedo, emission, radiance })
  }
  cards
}

fn MeshInstance::select_card_face(self : MeshInstance, world_normal : Vec3) -> (Int, Vec3) {
  let ln = self.xf.world_to_local_dir(world_normal)
  let ax = abs_d(ln.x)
  let ay = abs_d(ln.y)
  let az = abs_d(ln.z)
  if ax >= ay && ax >= az {
    (if ln.x >= 0.0 { 0 } else { 1 }, ln)
  } else if ay >= az {
    (if ln.y >= 0.0 { 2 } else { 3 }, ln)
  } else {
    (if ln.z >= 0.0 { 4 } else { 5 }, ln)
  }
}

fn MeshInstance::sample_surface_card(self : MeshInstance, world_pos : Vec3, world_normal : Vec3, local_half : Double) -> Vec3 {
  let (face, _) = self.select_card_face(world_normal)
  let lp = self.xf.world_to_local_point(world_pos)
  let span = local_half * 0.96

  let (uc, vc) = if face == 0 {
    (-lp.z, lp.y)
  } else if face == 1 {
    (lp.z, lp.y)
  } else if face == 2 {
    (lp.x, -lp.z)
  } else if face == 3 {
    (lp.x, lp.z)
  } else if face == 4 {
    (lp.x, lp.y)
  } else {
    (-lp.x, lp.y)
  }

  let fu = clamp_d((uc / span * 0.5 + 0.5) * card_res.to_double() - 0.5, 0.0, (card_res - 1).to_double())
  let fv = clamp_d((vc / span * 0.5 + 0.5) * card_res.to_double() - 0.5, 0.0, (card_res - 1).to_double())
  let ix = fu.to_int()
  let iy = fv.to_int()
  let ix1 = if ix + 1 < card_res { ix + 1 } else { ix }
  let iy1 = if iy + 1 < card_res { iy + 1 } else { iy }
  let tx = fu - ix.to_double()
  let ty = fv - iy.to_double()

  let card = self.cards[face]
  let c00 = card.radiance[iy * card_res + ix]
  let c10 = card.radiance[iy * card_res + ix1]
  let c01 = card.radiance[iy1 * card_res + ix]
  let c11 = card.radiance[iy1 * card_res + ix1]
  let r0 = c00.scale(1.0 - tx).add(c10.scale(tx))
  let r1 = c01.scale(1.0 - tx).add(c11.scale(tx))
  r0.scale(1.0 - ty).add(r1.scale(ty))
}
