/// Synthetic ground-truth 3D radiance field + 32^3 occupancy bitgrid for Instant-NGP.

pub const OCC_RES : Int = 32

pub struct OccupancyGrid {
  bits : Array[UInt]
  occupied_cells : Int
}

/// Procedural ground-truth NeRF scene in [-1, 1]^3:
/// - Sculpted central torus with helical iridescent color
/// - Floating emissive crystal spheres + checkerboard floor slab
pub fn eval_gt_field(p : Vec3, dir : Vec3) -> (Double, Vec3) {
  // Torus at origin: R=0.52, r=0.18
  let qx = (p.x * p.x + p.z * p.z).sqrt() - 0.52
  let d_torus = (qx * qx + p.y * p.y).sqrt() - 0.18

  // Orbiting spheres
  let d_s1 = p.sub(Vec3::new(-0.42, 0.36, 0.28)).len() - 0.20
  let d_s2 = p.sub(Vec3::new(0.45, -0.24, -0.32)).len() - 0.22
  let d_floor = abs_d(p.y + 0.65) - 0.06

  let d_min = min_d(min_d(d_torus, d_s1), min_d(d_s2, d_floor))
  if d_min > 0.08 {
    return (0.0, Vec3::zero())
  }

  let sigma = max_d(0.0, (0.06 - d_min) * 85.0)
  let view_mod = 0.15 * abs_d(dir.x) + 0.12 * max_d(0.0, dir.y)

  let rgb = if d_torus <= d_s1 && d_torus <= d_s2 && d_torus <= d_floor {
    let phase = p.x * 6.0 + p.z * 6.0
    Vec3::new(
      0.55 + 0.35 * sin_d(phase) + view_mod,
      0.40 + 0.35 * cos_d(phase + 1.2),
      0.70 + 0.25 * sin_d(p.y * 8.0),
    )
  } else if d_s1 <= d_s2 && d_s1 <= d_floor {
    Vec3::new(0.92, 0.45 + view_mod, 0.22)
  } else if d_s2 <= d_floor {
    Vec3::new(0.20, 0.78 + view_mod, 0.90)
  } else {
    let cx = ((p.x * 4.0).floor().to_int() + (p.z * 4.0).floor().to_int()) & 1
    if cx == 0 {
      Vec3::new(0.76, 0.74, 0.70)
    } else {
      Vec3::new(0.28, 0.32, 0.36)
    }
  }
  (sigma, rgb)
}

pub fn OccupancyGrid::build() -> OccupancyGrid {
  let words = (OCC_RES * OCC_RES * OCC_RES + 31) / 32
  let bits = Array::make(words, 0U)
  let mut occupied = 0
  let step = 2.0 / OCC_RES.to_double()
  for z = 0; z < OCC_RES; z = z + 1 {
    let pz = -1.0 + (z.to_double() + 0.5) * step
    for y = 0; y < OCC_RES; y = y + 1 {
      let py = -1.0 + (y.to_double() + 0.5) * step
      for x = 0; x < OCC_RES; x = x + 1 {
        let px = -1.0 + (x.to_double() + 0.5) * step
        let (sig, _) = eval_gt_field(Vec3::new(px, py, pz), Vec3::new(0.0, 0.0, -1.0))
        if sig > 0.05 {
          let idx = x + y * OCC_RES + z * OCC_RES * OCC_RES
          bits[idx >> 5] = bits[idx >> 5] | (1U << (idx & 31))
          occupied = occupied + 1
        }
      }
    }
  }
  { bits, occupied_cells: occupied }
}

pub fn OccupancyGrid::is_occupied(self : OccupancyGrid, p : Vec3) -> Bool {
  let nx = ((p.x + 1.0) * 0.5 * OCC_RES.to_double()).floor().to_int()
  let ny = ((p.y + 1.0) * 0.5 * OCC_RES.to_double()).floor().to_int()
  let nz = ((p.z + 1.0) * 0.5 * OCC_RES.to_double()).floor().to_int()
  if nx < 0 || nx >= OCC_RES || ny < 0 || ny >= OCC_RES || nz < 0 || nz >= OCC_RES {
    return false
  }
  let idx = nx + ny * OCC_RES + nz * OCC_RES * OCC_RES
  ((self.bits[idx >> 5] >> (idx & 31)) & 1U) != 0U
}

/// Fit the Instant-NGP hash grid + MLP against supervised stratified scene samples.
pub fn train_instant_ngp(
  grid : HashGrid,
  mlp : NerfMlp,
  occ : OccupancyGrid,
  rng : Pcg32,
) -> (Double, Int) {
  let mut total_loss = 0.0
  let mut steps = 0
  for epoch = 1; epoch <= 3; epoch = epoch + 1 {
    let lr = 0.025 / epoch.to_double()
    for _b = 0; _b < 160; _b = _b + 1 {
      let p = Vec3::new(
        rng.next_f64() * 1.9 - 0.95,
        rng.next_f64() * 1.9 - 0.95,
        rng.next_f64() * 1.9 - 0.95,
      )
      if !occ.is_occupied(p) && (_b & 3) != 0 {
        continue
      }
      let dir = Vec3::new(
        rng.next_f64() * 2.0 - 1.0,
        rng.next_f64() * 2.0 - 1.0,
        rng.next_f64() * 2.0 - 1.0,
      ).norm()
      let (gt_sig, gt_rgb) = eval_gt_field(p, dir)
      let p01 = Vec3::new((p.x + 1.0) * 0.5, (p.y + 1.0) * 0.5, (p.z + 1.0) * 0.5)
      steps = steps + 1
      total_loss = total_loss + train_sample(grid, mlp, p01, dir, gt_sig, gt_rgb, lr, steps)
    }
  }
  (total_loss, steps)
}
