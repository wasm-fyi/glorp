// Heterogeneous 32^3 Voxel Volume + 8^3 Macrocell Majorant & Residual Control Grid

struct VolumeGrid {
  res : Int          // Fine voxel resolution (32)
  macro_res : Int    // Macrocell resolution (8, each covering 4x4x4 fine voxels)
  bmin : Vec3
  bmax : Vec3
  voxel_size : Double
  macro_size : Double
  sigma_t : Array[Double]      // Extinction coefficient per fine voxel
  temperature : Array[Double]  // Incandescent temperature [0..1]
  majorant_max : Array[Double] // Exact upper bound sigma_t per 4x4x4 macrocell (with padding)
  control_min : Array[Double]  // Residual control extinction sigma_c per macrocell
  albedo : Vec3
  hg_g : Double
}

fn build_smoke_fire_volume() -> VolumeGrid {
  let res = 32
  let macro_res = 8
  let bmin = Vec3::new(-1.2, -1.2, -1.2)
  let bmax = Vec3::new(1.2, 1.2, 1.2)
  let voxel_size = (bmax.x - bmin.x) / res.to_double()
  let macro_size = (bmax.x - bmin.x) / macro_res.to_double()

  let n_vox = res * res * res
  let sigma_t : Array[Double] = Array::make(n_vox, 0.0)
  let temperature : Array[Double] = Array::make(n_vox, 0.0)

  // Synthesize turbulent rising billowing smoke & fire plume + orbiting cumulus wisps
  for z = 0; z < res; z = z + 1 {
    let wz = bmin.z + (z.to_double() + 0.5) * voxel_size
    for y = 0; y < res; y = y + 1 {
      let wy = bmin.y + (y.to_double() + 0.5) * voxel_size
      let height_t = clamp_d((wy - bmin.y) / (bmax.y - bmin.y), 0.0, 1.0)
      for x = 0; x < res; x = x + 1 {
        let wx = bmin.x + (x.to_double() + 0.5) * voxel_size

        // Rising swirled domain coordinate
        let swirl_ang = height_t * 1.8
        let sx = wx * @math.cos(swirl_ang) - wz * @math.sin(swirl_ang)
        let sz = wx * @math.sin(swirl_ang) + wz * @math.cos(swirl_ang)
        let n_val = fbm3(Vec3::new(sx * 2.4 + 3.1, wy * 2.2 - 1.2, sz * 2.4 + 0.7))

        // Main billowing plume envelope (wider near top, tight at base)
        let plume_r = 0.42 + 0.38 * @math.sin(height_t * 2.2)
        let d_axis = (wx * wx + wz * wz).sqrt()
        let base_mask = clamp_d(1.0 - d_axis / plume_r, 0.0, 1.0)
        let vert_mask = clamp_d(1.0 - abs_d(height_t - 0.52) / 0.50, 0.0, 1.0)

        // Secondary dense cloud lobe
        let dx2 = wx - 0.45
        let dy2 = wy - 0.25
        let dz2 = wz + 0.15
        let lobe2 = clamp_d(1.0 - (dx2 * dx2 + dy2 * dy2 + dz2 * dz2).sqrt() / 0.55, 0.0, 1.0)

        let raw_density = max_d(base_mask * vert_mask, lobe2 * 0.85) * (n_val * 1.65 - 0.28)
        let dens = clamp_d(raw_density * 4.8, 0.0, 6.5)

        // Hot fire core at the lower center of the plume
        let fire_dist = (wx * wx + (wy + 0.65) * (wy + 0.65) * 0.75 + wz * wz).sqrt()
        let fire_core = clamp_d(1.0 - fire_dist / 0.62, 0.0, 1.0)
        let temp = clamp_d(fire_core * (n_val * 1.4 - 0.25) * 1.35, 0.0, 1.0)

        let idx = (z * res + y) * res + x
        sigma_t[idx] = dens
        temperature[idx] = temp
      }
    }
  }

  // Build 8x8x8 macrocell majorant & residual control grid (each macrocell covers 4x4x4 fine voxels,
  // padded by 1-voxel halo so trilinear interpolation never exceeds the local majorant!)
  let n_macro = macro_res * macro_res * macro_res
  let majorant_max : Array[Double] = Array::make(n_macro, 0.0)
  let control_min : Array[Double] = Array::make(n_macro, 0.0)
  let block = res / macro_res

  for mz = 0; mz < macro_res; mz = mz + 1 {
    for my = 0; my < macro_res; my = my + 1 {
      for mx = 0; mx < macro_res; mx = mx + 1 {
        let mut vmax = 0.0
        let mut vmin = 1.0e9
        let mut vsum = 0.0
        let mut cnt = 0

        let x0 = if mx * block > 0 { mx * block - 1 } else { 0 }
        let y0 = if my * block > 0 { my * block - 1 } else { 0 }
        let z0 = if mz * block > 0 { mz * block - 1 } else { 0 }
        let x1 = if (mx + 1) * block < res { (mx + 1) * block } else { res - 1 }
        let y1 = if (my + 1) * block < res { (my + 1) * block } else { res - 1 }
        let z1 = if (mz + 1) * block < res { (mz + 1) * block } else { res - 1 }

        for z = z0; z <= z1; z = z + 1 {
          for y = y0; y <= y1; y = y + 1 {
            for x = x0; x <= x1; x = x + 1 {
              let v = sigma_t[(z * res + y) * res + x]
              if v > vmax { vmax = v }
              if v < vmin { vmin = v }
              vsum = vsum + v
              cnt = cnt + 1
            }
          }
        }
        let midx = (mz * macro_res + my) * macro_res + mx
        majorant_max[midx] = if vmax > 1.0e-5 { vmax * 1.02 } else { 0.0 }
        // Residual control extinction: midpoint between min and mean for tight ratio tracking
        let vmean = vsum / cnt.to_double()
        control_min[midx] = 0.5 * (vmin + vmean)
      }
    }
  }

  {
    res,
    macro_res,
    bmin,
    bmax,
    voxel_size,
    macro_size,
    sigma_t,
    temperature,
    majorant_max,
    control_min,
    albedo: Vec3::new(0.84, 0.86, 0.90),
    hg_g: 0.48,
  }
}

fn VolumeGrid::sample_trilinear(self : VolumeGrid, pos : Vec3) -> (Double, Double) {
  let fx = (pos.x - self.bmin.x) / self.voxel_size - 0.5
  let fy = (pos.y - self.bmin.y) / self.voxel_size - 0.5
  let fz = (pos.z - self.bmin.z) / self.voxel_size - 0.5

  let max_c = self.res - 1
  let clamp_i = fn(v : Int) -> Int {
    if v < 0 { 0 } else if v > max_c { max_c } else { v }
  }

  let ix0 = @math.floor(fx).to_int()
  let iy0 = @math.floor(fy).to_int()
  let iz0 = @math.floor(fz).to_int()
  let tx = clamp_d(fx - ix0.to_double(), 0.0, 1.0)
  let ty = clamp_d(fy - iy0.to_double(), 0.0, 1.0)
  let tz = clamp_d(fz - iz0.to_double(), 0.0, 1.0)

  let x0 = clamp_i(ix0)
  let x1 = clamp_i(ix0 + 1)
  let y0 = clamp_i(iy0)
  let y1 = clamp_i(iy0 + 1)
  let z0 = clamp_i(iz0)
  let z1 = clamp_i(iz0 + 1)

  let r = self.res
  let i000 = (z0 * r + y0) * r + x0
  let i100 = (z0 * r + y0) * r + x1
  let i010 = (z0 * r + y1) * r + x0
  let i110 = (z0 * r + y1) * r + x1
  let i001 = (z1 * r + y0) * r + x0
  let i101 = (z1 * r + y0) * r + x1
  let i011 = (z1 * r + y1) * r + x0
  let i111 = (z1 * r + y1) * r + x1

  let lerp3 = fn(arr : Array[Double]) -> Double {
    let x00 = arr[i000] * (1.0 - tx) + arr[i100] * tx
    let x10 = arr[i010] * (1.0 - tx) + arr[i110] * tx
    let x01 = arr[i001] * (1.0 - tx) + arr[i101] * tx
    let x11 = arr[i011] * (1.0 - tx) + arr[i111] * tx
    let y0v = x00 * (1.0 - ty) + x10 * ty
    let y1v = x01 * (1.0 - ty) + x11 * ty
    y0v * (1.0 - tz) + y1v * tz
  }

  (lerp3(self.sigma_t), lerp3(self.temperature))
}

fn intersect_volume_box(vol : VolumeGrid, ro : Vec3, rd : Vec3) -> (Bool, Double, Double) {
  let inv_x = if abs_d(rd.x) > 1.0e-9 { 1.0 / rd.x } else { 1.0e9 }
  let inv_y = if abs_d(rd.y) > 1.0e-9 { 1.0 / rd.y } else { 1.0e9 }
  let inv_z = if abs_d(rd.z) > 1.0e-9 { 1.0 / rd.z } else { 1.0e9 }

  let tx1 = (vol.bmin.x - ro.x) * inv_x
  let tx2 = (vol.bmax.x - ro.x) * inv_x
  let ty1 = (vol.bmin.y - ro.y) * inv_y
  let ty2 = (vol.bmax.y - ro.y) * inv_y
  let tz1 = (vol.bmin.z - ro.z) * inv_z
  let tz2 = (vol.bmax.z - ro.z) * inv_z

  let t_enter = max_d(0.0, max_d(max_d(min_d(tx1, tx2), min_d(ty1, ty2)), min_d(tz1, tz2)))
  let t_exit = min_d(min_d(max_d(tx1, tx2), max_d(ty1, ty2)), max_d(tz1, tz2))
  (t_exit > t_enter + 1.0e-5, t_enter, t_exit)
}
