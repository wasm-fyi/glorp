// Dongarra-Sorensen / Gu-Eisenstat deflation for Cuppen rank-1 update D + rho * z * z^T

fn prepare_and_deflate(
  d_in : Array[Double],
  z_in : Array[Double],
  q_in : Array[Double],
  n : Int,
  rho : Double
) -> DeflationPrep {
  // 1. Sort eigenvalues d_in ascending while permuting z and columns of Q
  let perm = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    perm[i] = i
  }
  for i = 1; i < n; i = i + 1 {
    let key_idx = perm[i]
    let key_val = d_in[key_idx]
    let mut j = i - 1
    while j >= 0 && d_in[perm[j]] > key_val {
      perm[j + 1] = perm[j]
      j = j - 1
    }
    perm[j + 1] = key_idx
  }

  let d_sorted = Array::make(n, 0.0)
  let z_sorted = Array::make(n, 0.0)
  let q_perm = Array::make(n * n, 0.0)
  for col = 0; col < n; col = col + 1 {
    let src = perm[col]
    d_sorted[col] = d_in[src]
    z_sorted[col] = z_in[src]
    for row = 0; row < n; row = row + 1 {
      q_perm[row * n + col] = q_in[row * n + src]
    }
  }

  // Tolerance scale following LAPACK dlaed2
  let mut max_d = 1.0
  let mut max_z = 0.0
  for i = 0; i < n; i = i + 1 {
    if d_sorted[i].abs() > max_d {
      max_d = d_sorted[i].abs()
    }
    if z_sorted[i].abs() > max_z {
      max_z = z_sorted[i].abs()
    }
  }
  let tol = 1.0e-12 * (if max_d > rho { max_d } else { rho })

  let mask : Array[DeflationState] = Array::make(n, DeflationState::Active)

  // 2. Deflation Pass 1: negligible z[i]
  for i = 0; i < n; i = i + 1 {
    if rho * z_sorted[i].abs() <= tol * (if max_z > 1.0 { max_z } else { 1.0 }) {
      z_sorted[i] = 0.0
      mask[i] = DeflationState::DeflatedSmallZ
    }
  }

  // 3. Deflation Pass 2: close eigenvalues d[i] ~ d[last_active] -> Givens rotation
  let mut last_active = -1
  for i = 0; i < n; i = i + 1 {
    match mask[i] {
      DeflatedSmallZ => continue
      _ => ()
    }
    if last_active < 0 {
      last_active = i
      continue
    }
    if (d_sorted[i] - d_sorted[last_active]).abs() <= tol {
      // Givens rotation in (last_active, i) plane to zero z_sorted[last_active]
      let zi = z_sorted[last_active]
      let zj = z_sorted[i]
      let r = hypot2(zi, zj)
      if r > 0.0 {
        let c = zj / r
        let s = zi / r
        z_sorted[last_active] = 0.0
        z_sorted[i] = r
        // Apply Givens rotation to columns (last_active, i) of q_perm
        for row = 0; row < n; row = row + 1 {
          let q0 = q_perm[row * n + last_active]
          let q1 = q_perm[row * n + i]
          q_perm[row * n + last_active] = c * q0 - s * q1
          q_perm[row * n + i] = s * q0 + c * q1
        }
      }
      mask[last_active] = DeflationState::DeflatedMerged
      last_active = i
    } else {
      last_active = i
    }
  }

  let active_d : Array[Double] = []
  let active_z : Array[Double] = []
  let active_cols : Array[Int] = []
  let deflated_cols : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    match mask[i] {
      Active => {
        active_d.push(d_sorted[i])
        active_z.push(z_sorted[i])
        active_cols.push(i)
      }
      _ => deflated_cols.push(i)
    }
  }

  {
    d_sorted,
    q_perm,
    active_d,
    active_z,
    active_cols,
    deflated_cols,
    mask,
    deflated_count: deflated_cols.length(),
  }
}
