const NX : Int = 24
const NY : Int = 24
const NZ : Int = 24
const NCELLS : Int = 13824 // 24 * 24 * 24
const PML_W : Int = 4

struct AcousticGrid3D {
  p : FixedArray[Double]
  vx : FixedArray[Double]
  vy : FixedArray[Double]
  vz : FixedArray[Double]
  kappa : FixedArray[Double]
  inv_rho_x : FixedArray[Double]
  inv_rho_y : FixedArray[Double]
  inv_rho_z : FixedArray[Double]
  // CPML auxiliary memory fields
  psi_vx_x : FixedArray[Double]
  psi_vy_y : FixedArray[Double]
  psi_vz_z : FixedArray[Double]
  psi_px_x : FixedArray[Double]
  psi_py_y : FixedArray[Double]
  psi_pz_z : FixedArray[Double]
}

fn idx3(i : Int, j : Int, k : Int) -> Int {
  (k * NY + j) * NX + i
}

fn new_acoustic_grid() -> AcousticGrid3D {
  {
    p: FixedArray::make(NCELLS, 0.0),
    vx: FixedArray::make(NCELLS, 0.0),
    vy: FixedArray::make(NCELLS, 0.0),
    vz: FixedArray::make(NCELLS, 0.0),
    kappa: FixedArray::make(NCELLS, 0.0),
    inv_rho_x: FixedArray::make(NCELLS, 0.0),
    inv_rho_y: FixedArray::make(NCELLS, 0.0),
    inv_rho_z: FixedArray::make(NCELLS, 0.0),
    psi_vx_x: FixedArray::make(NCELLS, 0.0),
    psi_vy_y: FixedArray::make(NCELLS, 0.0),
    psi_vz_z: FixedArray::make(NCELLS, 0.0),
    psi_px_x: FixedArray::make(NCELLS, 0.0),
    psi_py_y: FixedArray::make(NCELLS, 0.0),
    psi_pz_z: FixedArray::make(NCELLS, 0.0),
  }
}

fn reset_wavefields(g : AcousticGrid3D) -> Unit {
  for idx = 0; idx < NCELLS; idx = idx + 1 {
    g.p[idx] = 0.0
    g.vx[idx] = 0.0
    g.vy[idx] = 0.0
    g.vz[idx] = 0.0
    g.psi_vx_x[idx] = 0.0
    g.psi_vy_y[idx] = 0.0
    g.psi_vz_z[idx] = 0.0
    g.psi_px_x[idx] = 0.0
    g.psi_py_y[idx] = 0.0
    g.psi_pz_z[idx] = 0.0
  }
}

// Build heterogeneous 3D layered acoustic medium + spherical scatterer / cavity
fn init_heterogeneous_medium(g : AcousticGrid3D, variant : Int) -> Unit {
  let rho_tmp = FixedArray::make(NCELLS, 1.0)
  for k = 0; k < NZ; k = k + 1 {
    for j = 0; j < NY; j = j + 1 {
      for i = 0; i < NX; i = i + 1 {
        let idx = idx3(i, j, k)
        // Base 3-layer velocity & density profile along Z
        let mut c = if k < 9 {
          1500.0
        } else if k < 16 {
          2100.0
        } else {
          2800.0
        }
        let mut rho = if k < 9 {
          1000.0
        } else if k < 16 {
          1850.0
        } else {
          2300.0
        }

        // Spherical high-contrast anomaly or low-velocity lens
        let dx = i.to_double() - 13.5
        let dy = j.to_double() - 11.5
        let dz = k.to_double() - 12.0
        let r2 = dx * dx + dy * dy + dz * dz
        if variant == 0 {
          if r2 < 12.25 {
            c = 3400.0
            rho = 2650.0
          }
        } else {
          // Ellipsoidal low-velocity gas pocket / cavity
          let e2 = (dx * dx) / 14.0 + (dy * dy) / 9.0 + (dz * dz) / 6.0
          if e2 < 1.0 {
            c = 920.0
            rho = 680.0
          }
        }
        g.kappa[idx] = rho * c * c
        rho_tmp[idx] = rho
      }
    }
  }

  // Harmonic / arithmetic averaging of 1/rho on staggered velocity faces
  for k = 0; k < NZ; k = k + 1 {
    for j = 0; j < NY; j = j + 1 {
      for i = 0; i < NX; i = i + 1 {
        let idx = idx3(i, j, k)
        let r0 = rho_tmp[idx]
        let rx = if i + 1 < NX { rho_tmp[idx3(i + 1, j, k)] } else { r0 }
        let ry = if j + 1 < NY { rho_tmp[idx3(i, j + 1, k)] } else { r0 }
        let rz = if k + 1 < NZ { rho_tmp[idx3(i, j, k + 1)] } else { r0 }
        g.inv_rho_x[idx] = 2.0 / (r0 + rx)
        g.inv_rho_y[idx] = 2.0 / (r0 + ry)
        g.inv_rho_z[idx] = 2.0 / (r0 + rz)
      }
    }
  }
}

fn compute_total_energy(g : AcousticGrid3D) -> (Double, Double) {
  let mut potential = 0.0
  let mut kinetic = 0.0
  for idx = 0; idx < NCELLS; idx = idx + 1 {
    let pv = g.p[idx]
    potential = potential + (pv * pv) / g.kappa[idx]
    let vx = g.vx[idx]
    let vy = g.vy[idx]
    let vz = g.vz[idx]
    kinetic = kinetic +
      (vx * vx) / g.inv_rho_x[idx] +
      (vy * vy) / g.inv_rho_y[idx] +
      (vz * vz) / g.inv_rho_z[idx]
  }
  (0.5 * potential, 0.5 * kinetic)
}
