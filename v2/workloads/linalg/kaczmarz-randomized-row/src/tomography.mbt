pub struct SparseRows {
  m : Int
  n : Int
  nnz : Int
  row_ptr : FixedArray[Int]
  col_idx : FixedArray[Int]
  values : FixedArray[Double]
  row_norm2_sq : FixedArray[Double]
}

fn sin_f64(x : Double) -> Double {
  let two_pi = 6.28318530717958647692
  let pi = 3.14159265358979323846
  let mut t = x - (x / two_pi).floor() * two_pi
  if t > pi {
    t = t - two_pi
  }
  if t > pi * 0.5 {
    t = pi - t
  } else if t < -pi * 0.5 {
    t = -pi - t
  }
  let t2 = t * t
  let mut term = t
  let mut sum = t
  for k = 1; k <= 8; k = k + 1 {
    term = term * (-t2) / ((2 * k) * (2 * k + 1)).to_double()
    sum = sum + term
  }
  sum
}

fn cos_f64(x : Double) -> Double {
  sin_f64(x + 1.57079632679489661923)
}

/// Generates an overdetermined 2D CT Radon tomography system `A * x_true = b`
/// on a `grid_n x grid_n` image with `num_angles * rays_per_angle` rays and
/// heterogeneous row scaling (`weight_contrast` >= 1.0).
pub fn build_radon_tomography(
  grid_n : Int,
  num_angles : Int,
  rays_per_angle : Int,
  weight_contrast : Double
) -> (SparseRows, FixedArray[Double], FixedArray[Double]) {
  let n = grid_n * grid_n
  let max_m = num_angles * rays_per_angle
  let max_nnz = max_m * (2 * grid_n + 2)

  let row_ptr = FixedArray::make(max_m + 1, 0)
  let col_idx = FixedArray::make(max_nnz, 0)
  let values = FixedArray::make(max_nnz, 0.0)
  let row_norm2_sq = FixedArray::make(max_m, 0.0)
  let pixel_wt = FixedArray::make(n, 0.0)
  let pixel_seen = FixedArray::make(n, -1)
  let touched = FixedArray::make(n, 0)

  let half = 0.5 * grid_n.to_double()
  let num_steps = grid_n * 3
  let ds = (grid_n.to_double() * 1.45) / num_steps.to_double()
  let pi = 3.14159265358979323846

  let mut m = 0
  let mut ptr = 0

  for a = 0; a < num_angles; a = a + 1 {
    let theta = pi * a.to_double() / num_angles.to_double()
    let ct = cos_f64(theta)
    let st = sin_f64(theta)

    for r = 0; r < rays_per_angle; r = r + 1 {
      let s_offset = ((r.to_double() + 0.5) / rays_per_angle.to_double() - 0.5) * (grid_n.to_double() * 0.96)
      let scale = 1.0 + (weight_contrast - 1.0) * (((a * 7 + r * 3) % 11).to_double() / 10.0)

      let mut n_touched = 0
      for step = 0; step < num_steps; step = step + 1 {
        let t = (step.to_double() + 0.5) * ds - grid_n.to_double() * 0.725
        let x = half + s_offset * ct - t * st
        let y = half + s_offset * st + t * ct
        let ix = x.floor().to_int()
        let iy = y.floor().to_int()
        if ix >= 0 && ix < grid_n && iy >= 0 && iy < grid_n {
          let p = iy * grid_n + ix
          if pixel_seen[p] != m {
            pixel_seen[p] = m
            pixel_wt[p] = ds * scale
            touched[n_touched] = p
            n_touched = n_touched + 1
          } else {
            pixel_wt[p] = pixel_wt[p] + ds * scale
          }
        }
      }

      if n_touched == 0 {
        continue
      }

      // Sort touched pixel indices ascending for deterministic CSR row order
      for i = 1; i < n_touched; i = i + 1 {
        let key = touched[i]
        let mut j = i - 1
        while j >= 0 && touched[j] > key {
          touched[j + 1] = touched[j]
          j = j - 1
        }
        touched[j + 1] = key
      }

      row_ptr[m] = ptr
      let mut nrm2 = 0.0
      for i = 0; i < n_touched; i = i + 1 {
        let p = touched[i]
        let w = pixel_wt[p]
        col_idx[ptr] = p
        values[ptr] = w
        nrm2 = nrm2 + w * w
        ptr = ptr + 1
      }
      row_norm2_sq[m] = nrm2
      m = m + 1
    }
  }
  row_ptr[m] = ptr

  // Synthesize Shepp-Logan-like smooth phantom x_true
  let x_true = FixedArray::make(n, 0.0)
  for iy = 0; iy < grid_n; iy = iy + 1 {
    for ix = 0; ix < grid_n; ix = ix + 1 {
      let fx = (ix.to_double() + 0.5) / grid_n.to_double() - 0.5
      let fy = (iy.to_double() + 0.5) / grid_n.to_double() - 0.5
      let r2 = fx * fx + fy * fy
      let mut val = 0.15
      if r2 < 0.20 {
        val = 0.85
      }
      if (fx - 0.14) * (fx - 0.14) + (fy + 0.10) * (fy + 0.10) < 0.035 {
        val = 1.45
      }
      if (fx + 0.16) * (fx + 0.16) + (fy - 0.12) * (fy - 0.12) < 0.025 {
        val = 0.35
      }
      x_true[iy * grid_n + ix] = val
    }
  }

  // Compute exact projection RHS b = A * x_true
  let b = FixedArray::make(m, 0.0)
  for i = 0; i < m; i = i + 1 {
    let start = row_ptr[i]
    let end = row_ptr[i + 1]
    let mut sum = 0.0
    for k = start; k < end; k = k + 1 {
      sum = sum + values[k] * x_true[col_idx[k]]
    }
    b[i] = sum
  }

  ({ m, n, nnz: ptr, row_ptr, col_idx, values, row_norm2_sq }, b, x_true)
}
