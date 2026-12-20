pub let grid_nx : Int = 24
pub let grid_ny : Int = 24
pub let grid_nz : Int = 24

fn smin(a : Double, b : Double, k : Double) -> Double {
  let d = (a - b).abs()
  let h = if k - d > 0.0 { k - d } else { 0.0 }
  let m = if a < b { a } else { b }
  m - h * h * (0.25 / k)
}

fn eval_sdf_point(wx : Double, wy : Double, wz : Double, mode : Int) -> Double {
  if mode == 0 {
    // Pure sphere (Euler characteristic V - E + F = 2)
    (wx * wx + wy * wy + wz * wz).sqrt() - 1.25
  } else if mode == 1 {
    // Pure genus-1 torus in XY (Euler characteristic = 0)
    let qx = (wx * wx + wy * wy).sqrt() - 0.92
    (qx * qx + wz * wz).sqrt() - 0.38
  } else {
    // Double-torus / smooth union of two orthogonal capsules + central sphere
    let q0 = (wx * wx + wy * wy).sqrt() - 0.85
    let d0 = (q0 * q0 + wz * wz).sqrt() - 0.30
    let d1 = ((wx - 0.55) * (wx - 0.55) + wy * wy + wz * wz).sqrt() - 0.45
    let d2 = ((wx + 0.55) * (wx + 0.55) + wy * wy + wz * wz).sqrt() - 0.45
    smin(d0, smin(d1, d2, 0.2), 0.2)
  }
}

pub fn fill_z_slice(buf : FixedArray[Double], z : Int, mode : Int) -> Unit {
  let half = (grid_nx - 1).to_double() * 0.5
  let scale = 1.9 / half
  let wz = (z.to_double() - half) * scale
  for y = 0; y < grid_ny; y = y + 1 {
    let wy = (y.to_double() - half) * scale
    let row = y * grid_nx
    for x = 0; x < grid_nx; x = x + 1 {
      let wx = (x.to_double() - half) * scale
      buf[row + x] = eval_sdf_point(wx, wy, wz, mode)
    }
  }
}
