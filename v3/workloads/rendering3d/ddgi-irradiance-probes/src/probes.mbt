// DDGI Probe Volume: Octahedral Irradiance + Chebyshev Visibility Atlases

let irr_res : Int = 8
let irr_pad : Int = 10 // 8x8 + 1px border on each side
let vis_res : Int = 16
let vis_pad : Int = 18 // 16x16 + 1px border on each side

struct ProbeGrid {
  nx : Int
  ny : Int
  nz : Int
  origin : Vec3
  spacing : Vec3
  offsets : Array[Vec3]
  states : Array[Int] // 0 = active, 1 = off/sleeping
  // Flat octahedral atlases: probe_idx * (pad*pad)
  irr_r : Array[Double]
  irr_g : Array[Double]
  irr_b : Array[Double]
  vis_d : Array[Double]
  vis_d2 : Array[Double]
  mut rays_traced : Int
  mut backface_hits : Int
  mut probes_relocated : Int
  mut probes_disabled : Int
}

fn ProbeGrid::new(nx : Int, ny : Int, nz : Int, origin : Vec3, spacing : Vec3) -> ProbeGrid {
  let n = nx * ny * nz
  let irr_size = n * irr_pad * irr_pad
  let vis_size = n * vis_pad * vis_pad
  {
    nx,
    ny,
    nz,
    origin,
    spacing,
    offsets: Array::make(n, Vec3::zero()),
    states: Array::make(n, 0),
    irr_r: Array::make(irr_size, 0.0),
    irr_g: Array::make(irr_size, 0.0),
    irr_b: Array::make(irr_size, 0.0),
    vis_d: Array::make(vis_size, spacing.x * 2.0),
    vis_d2: Array::make(vis_size, spacing.x * spacing.x * 4.0),
    rays_traced: 0,
    backface_hits: 0,
    probes_relocated: 0,
    probes_disabled: 0,
  }
}

fn ProbeGrid::probe_idx(self : ProbeGrid, ix : Int, iy : Int, iz : Int) -> Int {
  (iz * self.ny + iy) * self.nx + ix
}

fn ProbeGrid::probe_world_pos(self : ProbeGrid, ix : Int, iy : Int, iz : Int) -> Vec3 {
  let idx = self.probe_idx(ix, iy, iz)
  let base = Vec3::new(
    self.origin.x + ix.to_double() * self.spacing.x,
    self.origin.y + iy.to_double() * self.spacing.y,
    self.origin.z + iz.to_double() * self.spacing.z,
  )
  base.add(self.offsets[idx])
}

// Copy 1-texel octahedral gutter borders so bilinear interpolation wraps cleanly across seams
fn copy_oct_borders(atlas : Array[Double], probe_idx : Int, inner_res : Int) -> Unit {
  let pad_res = inner_res + 2
  let base = probe_idx * pad_res * pad_res

  // Top & bottom borders (mirrored across octahedral edges)
  for x = 1; x <= inner_res; x = x + 1 {
    let mirror_x = inner_res + 1 - x
    atlas[base + 0 * pad_res + x] = atlas[base + 1 * pad_res + mirror_x]
    atlas[base + (pad_res - 1) * pad_res + x] = atlas[base + inner_res * pad_res + mirror_x]
  }
  // Left & right borders
  for y = 1; y <= inner_res; y = y + 1 {
    let mirror_y = inner_res + 1 - y
    atlas[base + y * pad_res + 0] = atlas[base + mirror_y * pad_res + 1]
    atlas[base + y * pad_res + (pad_res - 1)] = atlas[base + mirror_y * pad_res + inner_res]
  }
  // 4 corners (diagonally opposite interior corners)
  atlas[base + 0] = atlas[base + inner_res * pad_res + inner_res]
  atlas[base + (pad_res - 1)] = atlas[base + inner_res * pad_res + 1]
  atlas[base + (pad_res - 1) * pad_res] = atlas[base + 1 * pad_res + inner_res]
  atlas[base + (pad_res - 1) * pad_res + (pad_res - 1)] = atlas[base + 1 * pad_res + 1]
}

fn sample_atlas_bilinear(atlas : Array[Double], probe_idx : Int, inner_res : Int, dir : Vec3) -> Double {
  let pad_res = inner_res + 2
  let base = probe_idx * pad_res * pad_res
  let (ox, oy) = oct_encode(dir)
  let u = clamp_d(ox * 0.5 + 0.5, 0.0, 1.0)
  let v = clamp_d(oy * 0.5 + 0.5, 0.0, 1.0)

  // Map [0, 1] into interior texel centers [1.0, inner_res] in padded space
  let fx = u * inner_res.to_double() + 0.5
  let fy = v * inner_res.to_double() + 0.5
  let x0 = clamp_d(@math.floor(fx), 0.0, (pad_res - 2).to_double()).to_int()
  let y0 = clamp_d(@math.floor(fy), 0.0, (pad_res - 2).to_double()).to_int()
  let tx = clamp_d(fx - x0.to_double(), 0.0, 1.0)
  let ty = clamp_d(fy - y0.to_double(), 0.0, 1.0)

  let v00 = atlas[base + y0 * pad_res + x0]
  let v10 = atlas[base + y0 * pad_res + x0 + 1]
  let v01 = atlas[base + (y0 + 1) * pad_res + x0]
  let v11 = atlas[base + (y0 + 1) * pad_res + x0 + 1]

  let vx0 = v00 * (1.0 - tx) + v10 * tx
  let vx1 = v01 * (1.0 - tx) + v11 * tx
  vx0 * (1.0 - ty) + vx1 * ty
}

// Evaluate multi-bounce DDGI irradiance at world point P with surface normal N and view dir V
fn ProbeGrid::sample_irradiance(self : ProbeGrid, world_pos : Vec3, normal : Vec3, view_dir : Vec3) -> Vec3 {
  let bias = normal.scale(0.12).add(view_dir.scale(0.24))
  let sample_pos = world_pos.add(bias)

  let gx = clamp_d((sample_pos.x - self.origin.x) / self.spacing.x, 0.0, (self.nx - 1).to_double() - 1.0e-4)
  let gy = clamp_d((sample_pos.y - self.origin.y) / self.spacing.y, 0.0, (self.ny - 1).to_double() - 1.0e-4)
  let gz = clamp_d((sample_pos.z - self.origin.z) / self.spacing.z, 0.0, (self.nz - 1).to_double() - 1.0e-4)

  let bx = gx.to_int()
  let by = gy.to_int()
  let bz = gz.to_int()
  let fx = gx - bx.to_double()
  let fy = gy - by.to_double()
  let fz = gz - bz.to_double()

  let mut sum_irr = Vec3::zero()
  let mut sum_weight = 0.0

  for dz = 0; dz <= 1; dz = dz + 1 {
    let iz = min_d((bz + dz).to_double(), (self.nz - 1).to_double()).to_int()
    let wz = if dz == 0 { 1.0 - fz } else { fz }
    for dy = 0; dy <= 1; dy = dy + 1 {
      let iy = min_d((by + dy).to_double(), (self.ny - 1).to_double()).to_int()
      let wy = if dy == 0 { 1.0 - fy } else { fy }
      for dx = 0; dx <= 1; dx = dx + 1 {
        let ix = min_d((bx + dx).to_double(), (self.nx - 1).to_double()).to_int()
        let wx = if dx == 0 { 1.0 - fx } else { fx }

        let pid = self.probe_idx(ix, iy, iz)
        if self.states[pid] == 1 {
          continue
        }

        let p_pos = self.probe_world_pos(ix, iy, iz)
        let to_probe = p_pos.sub(world_pos)
        let dist_to_probe = to_probe.len()
        let dir_to_probe = if dist_to_probe > 1.0e-6 { to_probe.scale(1.0 / dist_to_probe) } else { normal }

        // Smooth backface wrap weight (Majercik et al. Eq 3)
        let wrap_cos = (dir_to_probe.dot(normal) + 1.0) * 0.5
        let mut w = wrap_cos * wrap_cos + 0.02

        // Chebyshev variance test from visibility octahedral atlas
        let dir_from_probe = if dist_to_probe > 1.0e-6 {
          sample_pos.sub(p_pos).normalize()
        } else {
          normal.neg()
        }
        let d_biased = sample_pos.sub(p_pos).len()
        let mean = sample_atlas_bilinear(self.vis_d, pid, vis_res, dir_from_probe)
        let mean2 = sample_atlas_bilinear(self.vis_d2, pid, vis_res, dir_from_probe)
        if d_biased > mean {
          let variance = max_d(abs_d(mean2 - mean * mean), 0.01)
          let diff = d_biased - mean
          let cheb = variance / (variance + diff * diff)
          w = w * clamp_d(cheb * cheb * cheb, 0.0, 1.0)
        }

        w = max_d(w, 1.0e-4) * (wx * wy * wz)
        let ir = sample_atlas_bilinear(self.irr_r, pid, irr_res, normal)
        let ig = sample_atlas_bilinear(self.irr_g, pid, irr_res, normal)
        let ib = sample_atlas_bilinear(self.irr_b, pid, irr_res, normal)
        sum_irr = sum_irr.add(Vec3::new(ir, ig, ib).scale(w))
        sum_weight = sum_weight + w
      }
    }
  }

  if sum_weight > 1.0e-6 {
    sum_irr.scale(1.0 / sum_weight)
  } else {
    Vec3::zero()
  }
}

// Run one DDGI probe raytracing + octahedral atlas integration pass
fn ProbeGrid::update_pass(self : ProbeGrid, scene : Scene, frame_idx : Int, hysteresis : Double, rng : Rng) -> Unit {
  let rays_per_probe = 56
  let inv_max_dist = 1.0 / (self.spacing.x * 2.5)
  let _ = inv_max_dist
  let max_ray_dist = 12.0

  // Per-frame spherical Fibonacci rotation offsets
  let angle_off = rng.next_f64() * 6.28318530718
  let z_off = rng.next_f64()

  let ray_dirs : Array[Vec3] = Array::make(rays_per_probe, Vec3::zero())
  let ray_rads : Array[Vec3] = Array::make(rays_per_probe, Vec3::zero())
  let ray_dists : Array[Double] = Array::make(rays_per_probe, max_ray_dist)

  for iz = 0; iz < self.nz; iz = iz + 1 {
    for iy = 0; iy < self.ny; iy = iy + 1 {
      for ix = 0; ix < self.nx; ix = ix + 1 {
        let pid = self.probe_idx(ix, iy, iz)
        let p_pos = self.probe_world_pos(ix, iy, iz)

        let mut backface_count = 0
        let mut min_front_dist = max_ray_dist
        let mut min_front_dir = Vec3::zero()
        let mut closest_back_dist = max_ray_dist
        let mut closest_back_dir = Vec3::zero()

        for r = 0; r < rays_per_probe; r = r + 1 {
          let dir = fibonacci_sphere_dir(r, rays_per_probe, angle_off, z_off)
          ray_dirs[r] = dir
          self.rays_traced = self.rays_traced + 1
          let hit = intersect_scene(scene, p_pos, dir, max_ray_dist)

          if !hit.hit {
            ray_dists[r] = max_ray_dist
            ray_rads[r] = sample_sky(scene, dir)
          } else if hit.backface {
            backface_count = backface_count + 1
            self.backface_hits = self.backface_hits + 1
            ray_dists[r] = -hit.t * 0.2
            ray_rads[r] = Vec3::zero()
            if hit.t < closest_back_dist {
              closest_back_dist = hit.t
              closest_back_dir = dir
            }
          } else {
            ray_dists[r] = min_d(hit.t, max_ray_dist)
            if hit.t < min_front_dist {
              min_front_dist = hit.t
              min_front_dir = dir
            }
            // Shade hit point: emission + direct sun + previous-frame multi-bounce DDGI irradiance!
            let mut rad = hit.emission
            let ndl = max_d(0.0, hit.normal.dot(scene.sun_dir))
            if ndl > 0.0 && shadow_visible(scene, hit.pos, hit.normal, scene.sun_dir, 18.0) {
              rad = rad.add(hit.albedo.mul(scene.sun_radiance).scale(ndl * 0.318309886))
            }
            if frame_idx > 0 {
              let indirect = self.sample_irradiance(hit.pos, hit.normal, dir.neg())
              rad = rad.add(hit.albedo.mul(indirect))
            }
            ray_rads[r] = rad
          }
        }

        // Probe relocation & classification on first frame
        if frame_idx == 0 {
          if backface_count * 4 >= rays_per_probe {
            // Probe likely trapped inside geometry: push toward closest backface exit or disable
            let step = closest_back_dir.scale(min_d(closest_back_dist + 0.35, 0.95))
            let new_off = self.offsets[pid].add(step)
            if new_off.len() < 1.1 {
              self.offsets[pid] = new_off
              self.probes_relocated = self.probes_relocated + 1
            } else {
              self.states[pid] = 1
              self.probes_disabled = self.probes_disabled + 1
            }
          } else if min_front_dist < 0.28 {
            // Gently nudge probe away from very close wall
            self.offsets[pid] = self.offsets[pid].sub(min_front_dir.scale(0.28 - min_front_dist))
            self.probes_relocated = self.probes_relocated + 1
          }
        }

        // Blend ray samples into 8x8 octahedral irradiance texels (cosine-weighted hemisphere)
        let irr_base = pid * irr_pad * irr_pad
        for ty = 0; ty < irr_res; ty = ty + 1 {
          let v = ((ty.to_double() + 0.5) / irr_res.to_double()) * 2.0 - 1.0
          for tx = 0; tx < irr_res; tx = tx + 1 {
            let u = ((tx.to_double() + 0.5) / irr_res.to_double()) * 2.0 - 1.0
            let tex_dir = oct_decode(u, v)

            let mut acc_rad = Vec3::zero()
            let mut acc_w = 0.0
            for r = 0; r < rays_per_probe; r = r + 1 {
              let w = max_d(0.0, tex_dir.dot(ray_dirs[r]))
              if w > 0.0 {
                acc_rad = acc_rad.add(ray_rads[r].scale(w))
                acc_w = acc_w + w
              }
            }
            let new_irr = if acc_w > 1.0e-6 { acc_rad.scale(1.0 / acc_w) } else { Vec3::zero() }
            let tidx = irr_base + (ty + 1) * irr_pad + (tx + 1)
            let h = if frame_idx == 0 { 0.0 } else { hysteresis }
            self.irr_r[tidx] = self.irr_r[tidx] * h + new_irr.x * (1.0 - h)
            self.irr_g[tidx] = self.irr_g[tidx] * h + new_irr.y * (1.0 - h)
            self.irr_b[tidx] = self.irr_b[tidx] * h + new_irr.z * (1.0 - h)
          }
        }
        copy_oct_borders(self.irr_r, pid, irr_res)
        copy_oct_borders(self.irr_g, pid, irr_res)
        copy_oct_borders(self.irr_b, pid, irr_res)

        // Blend ray distances into 16x16 Chebyshev visibility atlas (mean d and mean d^2)
        let vis_base = pid * vis_pad * vis_pad
        for ty = 0; ty < vis_res; ty = ty + 1 {
          let v = ((ty.to_double() + 0.5) / vis_res.to_double()) * 2.0 - 1.0
          for tx = 0; tx < vis_res; tx = tx + 1 {
            let u = ((tx.to_double() + 0.5) / vis_res.to_double()) * 2.0 - 1.0
            let tex_dir = oct_decode(u, v)

            let mut acc_d = 0.0
            let mut acc_d2 = 0.0
            let mut acc_w = 0.0
            for r = 0; r < rays_per_probe; r = r + 1 {
              let c = max_d(0.0, tex_dir.dot(ray_dirs[r]))
              if c > 0.05 {
                let w = @math.pow(c, 16.0)
                let d = max_d(0.0, ray_dists[r])
                acc_d = acc_d + d * w
                acc_d2 = acc_d2 + d * d * w
                acc_w = acc_w + w
              }
            }
            let new_d = if acc_w > 1.0e-6 { acc_d / acc_w } else { max_ray_dist }
            let new_d2 = if acc_w > 1.0e-6 { acc_d2 / acc_w } else { max_ray_dist * max_ray_dist }
            let tidx = vis_base + (ty + 1) * vis_pad + (tx + 1)
            let h = if frame_idx == 0 { 0.0 } else { hysteresis }
            self.vis_d[tidx] = self.vis_d[tidx] * h + new_d * (1.0 - h)
            self.vis_d2[tidx] = self.vis_d2[tidx] * h + new_d2 * (1.0 - h)
          }
        }
        copy_oct_borders(self.vis_d, pid, vis_res)
        copy_oct_borders(self.vis_d2, pid, vis_res)
      }
    }
  }
}
