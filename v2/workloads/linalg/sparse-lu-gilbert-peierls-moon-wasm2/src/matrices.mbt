// ============================================================================
// Realistic Sparse Matrix Benchmark Suite
//   1. 2D Anisotropic Convection-Diffusion PDE (22x22 = 484)
//   2. 3D Helical Advection-Diffusion Grid (8x8x8 = 512)
//   3. Indefinite MNA Analog Circuit Netlist (320 unknowns: 256 nodes + 64 branches)
//   4. Coupled Thermo-Mechanical 2-DOF FEM Mesh (180 nodes x 2 = 360)
//   5. Bordered Arrowhead Schur System (300 unknowns with 10 dense border rows/cols)
// ============================================================================

pub struct BenchmarkCase {
  id : Int
  matrix : CscMatrix
  x_true : Array[Double]
  rhs : Array[Double]
  pivot_tol : Double
  use_equilibration : Bool
}

fn make_ground_truth(n : Int, seed : Int) -> Array[Double] {
  let x = Array::make(n, 0.0)
  let mut st : UInt64 = (seed.to_uint64() + 1UL) * 0x9e3779b97f4a7c15UL
  for i = 0; i < n; i = i + 1 {
    st = st * 6364136223846793005UL + 1442695040888963407UL
    let u = ((st >> 11) & 0x1fffffUL).to_double() / 2097152.0
    x[i] = (u - 0.5) * 4.0 + (i % 7).to_double() * 0.15
  }
  x
}

/// 1. 2D Convection-Diffusion PDE on nx x ny grid with spatially varying skew velocity.
pub fn build_convection_diffusion_2d(nx : Int, ny : Int) -> BenchmarkCase {
  let n = nx * ny
  let tb = TripletBuilder::new(n, n)
  let h = 1.0 / (nx + 1).to_double()
  let eps = 0.035

  for iy = 0; iy < ny; iy = iy + 1 {
    let y = (iy + 1).to_double() * h
    for ix = 0; ix < nx; ix = ix + 1 {
      let x = (ix + 1).to_double() * h
      let row = iy * nx + ix
      // Divergent swirling velocity field (vx, vy)
      let vx = 1.8 * (y - 0.5) + 0.4 * (1.0 - 2.0 * x)
      let vy = -1.6 * (x - 0.5) + 0.35 * (y - 0.3)
      let diff_x = eps * (1.0 + 0.6 * x)
      let diff_y = eps * (1.0 + 0.4 * (1.0 - y))

      let mut diag = 2.0 * (diff_x + diff_y) / (h * h) + 0.25
      let mut w_west = -diff_x / (h * h)
      let mut w_east = -diff_x / (h * h)
      let mut w_south = -diff_y / (h * h)
      let mut w_north = -diff_y / (h * h)

      // Upwind + central hybrid advection
      if vx >= 0.0 {
        diag = diag + vx / h
        w_west = w_west - vx / h
      } else {
        diag = diag - vx / h
        w_east = w_east + vx / h
      }
      if vy >= 0.0 {
        diag = diag + vy / h
        w_south = w_south - vy / h
      } else {
        diag = diag - vy / h
        w_north = w_north + vy / h
      }

      tb.add(row, row, diag)
      if ix > 0 {
        tb.add(row, row - 1, w_west)
      }
      if ix + 1 < nx {
        tb.add(row, row + 1, w_east)
      }
      if iy > 0 {
        tb.add(row, row - nx, w_south)
      }
      if iy + 1 < ny {
        tb.add(row, row + nx, w_north)
      }
      // Cross-derivative skew coupling
      if ix > 0 && iy > 0 {
        tb.add(row, row - nx - 1, 0.12 * eps / (h * h))
      }
      if ix + 1 < nx && iy + 1 < ny {
        tb.add(row, row + nx + 1, -0.09 * eps / (h * h))
      }
    }
  }

  let mat = tb.to_csc()
  let x_true = make_ground_truth(n, 101)
  let rhs = mat.spmv(x_true)
  { id: 1, matrix: mat, x_true, rhs, pivot_tol: 0.1, use_equilibration: false }
}

/// 2. 3D Helical Advection-Reaction-Diffusion PDE on nx x ny x nz grid.
pub fn build_advection_3d(nx : Int, ny : Int, nz : Int) -> BenchmarkCase {
  let n = nx * ny * nz
  let tb = TripletBuilder::new(n, n)
  let h = 1.0 / (nx + 1).to_double()
  let d = 0.08

  for iz = 0; iz < nz; iz = iz + 1 {
    let z = (iz + 1).to_double() * h
    for iy = 0; iy < ny; iy = iy + 1 {
      let y = (iy + 1).to_double() * h
      for ix = 0; ix < nx; ix = ix + 1 {
        let x = (ix + 1).to_double() * h
        let idx = (iz * ny + iy) * nx + ix
        let vx = 1.2 * (y - 0.5)
        let vy = -1.2 * (x - 0.5)
        let vz = 0.9 * (0.5 + 0.4 * z)

        let inv_h2 = d / (h * h)
        let mut diag = 6.0 * inv_h2 + 0.5 + (abs_f64(vx) + abs_f64(vy) + abs_f64(vz)) / h
        tb.add(idx, idx, diag)

        let c_xm = -inv_h2 - (if vx > 0.0 { vx / h } else { 0.0 })
        let c_xp = -inv_h2 + (if vx < 0.0 { vx / h } else { 0.0 })
        let c_ym = -inv_h2 - (if vy > 0.0 { vy / h } else { 0.0 })
        let c_yp = -inv_h2 + (if vy < 0.0 { vy / h } else { 0.0 })
        let c_zm = -inv_h2 - (if vz > 0.0 { vz / h } else { 0.0 })
        let c_zp = -inv_h2 + (if vz < 0.0 { vz / h } else { 0.0 })

        if ix > 0 {
          tb.add(idx, idx - 1, c_xm)
        }
        if ix + 1 < nx {
          tb.add(idx, idx + 1, c_xp)
        }
        if iy > 0 {
          tb.add(idx, idx - nx, c_ym)
        }
        if iy + 1 < ny {
          tb.add(idx, idx + nx, c_yp)
        }
        if iz > 0 {
          tb.add(idx, idx - nx * ny, c_zm)
        }
        if iz + 1 < nz {
          tb.add(idx, idx + nx * ny, c_zp)
        }
        diag = diag + 0.0
      }
    }
  }

  let mat = tb.to_csc()
  let x_true = make_ground_truth(n, 202)
  let rhs = mat.spmv(x_true)
  { id: 2, matrix: mat, x_true, rhs, pivot_tol: 0.1, use_equilibration: false }
}

/// 3. Modified Nodal Analysis (MNA) Circuit Netlist:
///    [ G   B ] [ v ] = [ i_src ]
///    [ B^T 0 ] [ j ]   [ e_src ]
///    Zero diagonal on branch-current rows forces genuine off-diagonal partial pivoting!
pub fn build_mna_circuit(num_nodes : Int, num_branches : Int) -> BenchmarkCase {
  let n = num_nodes + num_branches
  let tb = TripletBuilder::new(n, n)

  // Conductance submatrix G (mesh + ladder + active VCCS transconductances)
  for i = 0; i < num_nodes; i = i + 1 {
    // Shunt conductance to ground
    let g_gnd = 0.02 + 0.005 * ((i * 7) % 11).to_double()
    tb.add(i, i, g_gnd)

    // Neighbor resistor in 16-wide mesh
    let gx = i % 16
    let gy = i / 16
    if gx + 1 < 16 && i + 1 < num_nodes {
      let g = 1.0 + 0.2 * ((i * 3) % 5).to_double()
      tb.add(i, i, g)
      tb.add(i + 1, i + 1, g)
      tb.add(i, i + 1, -g)
      tb.add(i + 1, i, -g)
    }
    if gy + 1 < num_nodes / 16 {
      let nb = i + 16
      let g = 0.8 + 0.15 * ((i * 5) % 7).to_double()
      tb.add(i, i, g)
      tb.add(nb, nb, g)
      tb.add(i, nb, -g)
      tb.add(nb, i, -g)
    }
    // Unsymmetric transistor VCCS (voltage-controlled current source)
    if i >= 2 && i + 3 < num_nodes && i % 4 == 0 {
      let gm = 0.45 + 0.05 * (i % 3).to_double()
      tb.add(i, i - 1, gm)
      tb.add(i + 1, i - 1, -gm)
    }
  }

  // Voltage source / ideal inductor incidence blocks B and B^T (zero diagonal!)
  for b = 0; b < num_branches; b = b + 1 {
    let br = num_nodes + b
    let pos_node = (b * 4) % num_nodes
    let neg_node = (b * 4 + 2) % num_nodes
    tb.add(pos_node, br, 1.0)
    tb.add(br, pos_node, 1.0)
    if b % 3 != 0 && neg_node != pos_node {
      tb.add(neg_node, br, -1.0)
      tb.add(br, neg_node, -1.0)
    }
    // Small series inductance impedance on half the branches, exact 0 on voltage sources
    if b % 2 == 1 {
      tb.add(br, br, -0.05 * (1.0 + (b % 4).to_double()))
    }
  }

  let mat = tb.to_csc()
  let x_true = make_ground_truth(n, 303)
  let rhs = mat.spmv(x_true)
  { id: 3, matrix: mat, x_true, rhs, pivot_tol: 1.0, use_equilibration: true }
}

/// 4. Coupled 2-DOF Thermo-Mechanical FEM Grid (15 x 12 nodes x 2 DOFs = 360).
pub fn build_thermo_mechanical_fem(nx : Int, ny : Int) -> BenchmarkCase {
  let num_nodes = nx * ny
  let n = num_nodes * 2
  let tb = TripletBuilder::new(n, n)

  for iy = 0; iy < ny; iy = iy + 1 {
    for ix = 0; ix < nx; ix = ix + 1 {
      let node = iy * nx + ix
      let u = node * 2       // displacement DOF
      let t = node * 2 + 1   // temperature DOF

      // Elastic + thermal diagonal stiffness
      let mut kuu = 8.0 + 0.5 * (ix % 4).to_double()
      let mut ktt = 4.5 + 0.3 * (iy % 5).to_double()
      // Unsymmetric thermo-elastic coupling (thermal expansion drives stress,
      // dissipation drives heat weakly)
      tb.add(u, t, -0.85)
      tb.add(t, u, 0.22)

      // 4-neighbor + diagonal FEM couplings
      let dirs = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1)]
      for d = 0; d < dirs.length(); d = d + 1 {
        let (dx, dy) = dirs[d]
        let jx = ix + dx
        let jy = iy + dy
        if jx >= 0 && jx < nx && jy >= 0 && jy < ny {
          let nb = jy * nx + jx
          let nu = nb * 2
          let nt = nb * 2 + 1
          let w = if dx != 0 && dy != 0 { 0.45 } else { 1.35 }
          tb.add(u, nu, -w)
          tb.add(t, nt, -0.75 * w)
          tb.add(u, nt, 0.18 * (dx - dy).to_double())
          kuu = kuu + w
          ktt = ktt + 0.75 * w
        }
      }
      tb.add(u, u, kuu)
      tb.add(t, t, ktt)
    }
  }

  let mat = tb.to_csc()
  let x_true = make_ground_truth(n, 404)
  let rhs = mat.spmv(x_true)
  { id: 4, matrix: mat, x_true, rhs, pivot_tol: 0.25, use_equilibration: true }
}

/// 5. Bordered Arrowhead / Schur System: banded interior coupled to 8 global border rows/cols.
///    AMD pushes the 8 dense border columns to the end, preventing catastrophic O(n^2) fill!
pub fn build_bordered_arrowhead(n : Int, border : Int) -> BenchmarkCase {
  let tb = TripletBuilder::new(n, n)
  let interior = n - border

  // Place dense border variables deliberately at the FRONT (indices 0..border-1)
  // so unpermuted LU suffers huge fill while AMD moves them to the back!
  for b = 0; b < border; b = b + 1 {
    tb.add(b, b, 12.0 + b.to_double() * 1.3)
    for k = 0; k < border; k = k + 1 {
      if k != b {
        tb.add(b, k, 0.15 * ((b + k) % 3 + 1).to_double())
      }
    }
  }

  // Banded unsymmetric interior blocks coupled to global border variables
  for idx = 0; idx < interior; idx = idx + 1 {
    let i = border + idx
    tb.add(i, i, 5.2 + 0.1 * (idx % 9).to_double())
    if idx > 0 {
      tb.add(i, i - 1, -1.45)
    }
    if idx + 1 < interior {
      tb.add(i, i + 1, -1.15)
    }
    if idx >= 4 {
      tb.add(i, i - 4, -0.35)
    }
    if idx + 4 < interior {
      tb.add(i, i + 4, 0.28)
    }
    // Couple every interior node to 2 border constraints
    let b1 = idx % border
    let b2 = (idx * 3 + 1) % border
    let c1 = 0.22 * (1.0 + (idx % 5).to_double() * 0.1)
    let c2 = -0.18 * (1.0 + (idx % 4).to_double() * 0.12)
    tb.add(i, b1, c1)
    tb.add(b1, i, -c1 * 0.8)
    tb.add(i, b2, c2)
    tb.add(b2, i, c2 * 0.9)
  }

  let mat = tb.to_csc()
  let x_true = make_ground_truth(n, 505)
  let rhs = mat.spmv(x_true)
  { id: 5, matrix: mat, x_true, rhs, pivot_tol: 0.1, use_equilibration: true }
}
