const GRID_N : Int = 24
const GRID_SIZE : Int = 13824 // 24 * 24 * 24
const INF_DIST : Double = 1000.0

priv struct EikonalGrid {
  u : FixedArray[Double]
  frozen : FixedArray[Bool]
  sign : FixedArray[Int] // +1 outside, -1 inside
  h : Double
}

fn EikonalGrid::new(h : Double) -> EikonalGrid {
  {
    u: FixedArray::make(GRID_SIZE, INF_DIST),
    frozen: FixedArray::make(GRID_SIZE, false),
    sign: FixedArray::make(GRID_SIZE, 1),
    h,
  }
}

fn grid_idx(i : Int, j : Int, k : Int) -> Int {
  (k * GRID_N + j) * GRID_N + i
}

fn coord_of(idx : Int, h : Double) -> Double {
  -1.0 + idx.to_double() * h
}

fn min2(a : Double, b : Double) -> Double {
  if a < b { a } else { b }
}

fn max2(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn abs_f(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

/// Godunov upwind Eikonal local quadratic update at voxel (i, j, k).
fn solve_voxel(u : FixedArray[Double], i : Int, j : Int, k : Int, h : Double) -> Double {
  let idx = grid_idx(i, j, k)
  let u_cur = u[idx]

  let ax = if i == 0 {
    u[grid_idx(1, j, k)]
  } else if i == GRID_N - 1 {
    u[grid_idx(GRID_N - 2, j, k)]
  } else {
    min2(u[grid_idx(i - 1, j, k)], u[grid_idx(i + 1, j, k)])
  }

  let ay = if j == 0 {
    u[grid_idx(i, 1, k)]
  } else if j == GRID_N - 1 {
    u[grid_idx(i, GRID_N - 2, k)]
  } else {
    min2(u[grid_idx(i, j - 1, k)], u[grid_idx(i, j + 1, k)])
  }

  let az = if k == 0 {
    u[grid_idx(i, j, 1)]
  } else if k == GRID_N - 1 {
    u[grid_idx(i, j, GRID_N - 2)]
  } else {
    min2(u[grid_idx(i, j, k - 1)], u[grid_idx(i, j, k + 1)])
  }

  // Sort (ax, ay, az) -> a0 <= a1 <= a2
  let mut a0 = ax
  let mut a1 = ay
  let mut a2 = az
  if a0 > a1 {
    let t = a0
    a0 = a1
    a1 = t
  }
  if a1 > a2 {
    let t = a1
    a1 = a2
    a2 = t
  }
  if a0 > a1 {
    let t = a0
    a0 = a1
    a1 = t
  }

  if a0 >= INF_DIST {
    return u_cur
  }

  // 1D upwind solution
  let x1 = a0 + h
  if x1 <= a1 {
    return min2(u_cur, x1)
  }

  // 2D upwind solution: (x - a0)^2 + (x - a1)^2 = h^2
  let diff10 = a1 - a0
  let disc2 = 2.0 * h * h - diff10 * diff10
  if disc2 >= 0.0 {
    let x2 = 0.5 * (a0 + a1 + disc2.sqrt())
    if x2 <= a2 {
      return min2(u_cur, x2)
    }
  }

  // 3D upwind solution: (x - a0)^2 + (x - a1)^2 + (x - a2)^2 = h^2
  let s = a0 + a1 + a2
  let s2 = a0 * a0 + a1 * a1 + a2 * a2
  let disc3 = s * s - 3.0 * (s2 - h * h)
  if disc3 >= 0.0 {
    let x3 = (s + disc3.sqrt()) / 3.0
    return min2(u_cur, x3)
  }
  u_cur
}

fn sweep_pass(
  grid : EikonalGrid,
  i_start : Int,
  i_end : Int,
  di : Int,
  j_start : Int,
  j_end : Int,
  dj : Int,
  k_start : Int,
  k_end : Int,
  dk : Int
) -> Unit {
  let u = grid.u
  let frozen = grid.frozen
  let h = grid.h

  let mut k = k_start
  while k != k_end {
    let mut j = j_start
    while j != j_end {
      let mut i = i_start
      while i != i_end {
        let idx = grid_idx(i, j, k)
        if !frozen[idx] {
          u[idx] = solve_voxel(u, i, j, k, h)
        }
        i = i + di
      }
      j = j + dj
    }
    k = k + dk
  }
}

/// Runs Zhao's 8 alternating directional Gauss-Seidel sweeps over the 3D grid.
fn fast_sweep_8(grid : EikonalGrid, rounds : Int) -> Unit {
  let n = GRID_N
  for _r = 0; _r < rounds; _r = _r + 1 {
    sweep_pass(grid, 0, n, 1, 0, n, 1, 0, n, 1)
    sweep_pass(grid, n - 1, -1, -1, 0, n, 1, 0, n, 1)
    sweep_pass(grid, 0, n, 1, n - 1, -1, -1, 0, n, 1)
    sweep_pass(grid, n - 1, -1, -1, n - 1, -1, -1, 0, n, 1)
    sweep_pass(grid, 0, n, 1, 0, n, 1, n - 1, -1, -1)
    sweep_pass(grid, n - 1, -1, -1, 0, n, 1, n - 1, -1, -1)
    sweep_pass(grid, 0, n, 1, n - 1, -1, -1, n - 1, -1, -1)
    sweep_pass(grid, n - 1, -1, -1, n - 1, -1, -1, n - 1, -1, -1)
  }
}

fn seed_sphere(grid : EikonalGrid, radius : Double) -> Unit {
  let h = grid.h
  let band = 1.25 * h
  for k = 0; k < GRID_N; k = k + 1 {
    let z = coord_of(k, h)
    for j = 0; j < GRID_N; j = j + 1 {
      let y = coord_of(j, h)
      for i = 0; i < GRID_N; i = i + 1 {
        let x = coord_of(i, h)
        let d = (x * x + y * y + z * z).sqrt() - radius
        let idx = grid_idx(i, j, k)
        grid.sign[idx] = if d < 0.0 { -1 } else { 1 }
        if abs_f(d) <= band {
          grid.u[idx] = abs_f(d)
          grid.frozen[idx] = true
        } else {
          grid.u[idx] = INF_DIST
          grid.frozen[idx] = false
        }
      }
    }
  }
}

fn seed_csg_torus_sphere(grid : EikonalGrid) -> Unit {
  let h = grid.h
  let band = 1.35 * h
  for k = 0; k < GRID_N; k = k + 1 {
    let z = coord_of(k, h)
    for j = 0; j < GRID_N; j = j + 1 {
      let y = coord_of(j, h)
      for i = 0; i < GRID_N; i = i + 1 {
        let x = coord_of(i, h)
        // Torus in XZ plane (R=0.52, r=0.18) union sphere (center=(0.15, 0.25, -0.1), r=0.32)
        let qx = (x * x + z * z).sqrt() - 0.52
        let d_torus = (qx * qx + y * y).sqrt() - 0.18
        let dx = x - 0.15
        let dy = y - 0.25
        let dz = z + 0.10
        let d_sph = (dx * dx + dy * dy + dz * dz).sqrt() - 0.32
        let d = min2(d_torus, d_sph)

        let idx = grid_idx(i, j, k)
        grid.sign[idx] = if d < 0.0 { -1 } else { 1 }
        if abs_f(d) <= band {
          grid.u[idx] = abs_f(d)
          grid.frozen[idx] = true
        } else {
          grid.u[idx] = INF_DIST
          grid.frozen[idx] = false
        }
      }
    }
  }
}

/// Computes average upwind |grad u| - 1 error on interior non-frozen voxels.
fn mean_eikonal_residual(grid : EikonalGrid) -> Double {
  let u = grid.u
  let h = grid.h
  let mut sum_err = 0.0
  let mut cnt = 0
  for k = 1; k < GRID_N - 1; k = k + 1 {
    for j = 1; j < GRID_N - 1; j = j + 1 {
      for i = 1; i < GRID_N - 1; i = i + 1 {
        let idx = grid_idx(i, j, k)
        if !grid.frozen[idx] {
          let uc = u[idx]
          let gx = max2(0.0, uc - min2(u[grid_idx(i - 1, j, k)], u[grid_idx(i + 1, j, k)])) / h
          let gy = max2(0.0, uc - min2(u[grid_idx(i, j - 1, k)], u[grid_idx(i, j + 1, k)])) / h
          let gz = max2(0.0, uc - min2(u[grid_idx(i, j, k - 1)], u[grid_idx(i, j, k + 1)])) / h
          let grad_norm = (gx * gx + gy * gy + gz * gz).sqrt()
          sum_err = sum_err + abs_f(grad_norm - 1.0)
          cnt = cnt + 1
        }
      }
    }
  }
  if cnt > 0 { sum_err / cnt.to_double() } else { 0.0 }
}
