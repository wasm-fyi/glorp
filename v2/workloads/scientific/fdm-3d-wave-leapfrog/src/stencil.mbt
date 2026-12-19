const C1 : Double = 1.125        // 9/8
const C2 : Double = -0.041666666666666664 // -1/24

// Staggered 4th-order velocity leapfrog update:
//   vx(i+1/2, j, k) -= dt * inv_rho_x * dP/dx_tilde
//   vy(i, j+1/2, k) -= dt * inv_rho_y * dP/dy_tilde
//   vz(i, j, k+1/2) -= dt * inv_rho_z * dP/dz_tilde
fn step_velocity_4th(
  g : AcousticGrid3D,
  ax : CpmlAxis,
  ay : CpmlAxis,
  az : CpmlAxis,
  inv_dh : Double,
  dt : Double
) -> Unit {
  let sxy = NX
  let sz = NX * NY

  for k = 1; k < NZ - 2; k = k + 1 {
    let az_b = az.b_half[k]
    let az_a = az.a_half[k]
    let az_ik = az.inv_k_half[k]
    for j = 1; j < NY - 2; j = j + 1 {
      let ay_b = ay.b_half[j]
      let ay_a = ay.a_half[j]
      let ay_ik = ay.inv_k_half[j]
      let row = k * sz + j * sxy

      for i = 1; i < NX - 2; i = i + 1 {
        let idx = row + i

        // dp/dx at (i+1/2, j, k)
        let p_xp1 = g.p[idx + 1]
        let p_x0 = g.p[idx]
        let p_xp2 = if i + 2 < NX { g.p[idx + 2] } else { 0.0 }
        let p_xm1 = g.p[idx - 1]
        let dpdx = inv_dh * (C1 * (p_xp1 - p_x0) + C2 * (p_xp2 - p_xm1))
        let psi_x = ax.b_half[i] * g.psi_px_x[idx] + ax.a_half[i] * dpdx
        g.psi_px_x[idx] = psi_x
        g.vx[idx] = g.vx[idx] - dt * g.inv_rho_x[idx] * (ax.inv_k_half[i] * dpdx + psi_x)

        // dp/dy at (i, j+1/2, k)
        let p_yp1 = g.p[idx + sxy]
        let p_yp2 = if j + 2 < NY { g.p[idx + 2 * sxy] } else { 0.0 }
        let p_ym1 = g.p[idx - sxy]
        let dpdy = inv_dh * (C1 * (p_yp1 - p_x0) + C2 * (p_yp2 - p_ym1))
        let psi_y = ay_b * g.psi_py_y[idx] + ay_a * dpdy
        g.psi_py_y[idx] = psi_y
        g.vy[idx] = g.vy[idx] - dt * g.inv_rho_y[idx] * (ay_ik * dpdy + psi_y)

        // dp/dz at (i, j, k+1/2)
        let p_zp1 = g.p[idx + sz]
        let p_zp2 = if k + 2 < NZ { g.p[idx + 2 * sz] } else { 0.0 }
        let p_zm1 = g.p[idx - sz]
        let dpdz = inv_dh * (C1 * (p_zp1 - p_x0) + C2 * (p_zp2 - p_zm1))
        let psi_z = az_b * g.psi_pz_z[idx] + az_a * dpdz
        g.psi_pz_z[idx] = psi_z
        g.vz[idx] = g.vz[idx] - dt * g.inv_rho_z[idx] * (az_ik * dpdz + psi_z)
      }
    }
  }
}

// Staggered 4th-order pressure leapfrog update:
//   p(i, j, k) -= dt * kappa * (dvx/dx_tilde + dvy/dy_tilde + dvz/dz_tilde)
fn step_pressure_4th(
  g : AcousticGrid3D,
  ax : CpmlAxis,
  ay : CpmlAxis,
  az : CpmlAxis,
  inv_dh : Double,
  dt : Double
) -> Unit {
  let sxy = NX
  let sz = NX * NY

  for k = 2; k < NZ - 1; k = k + 1 {
    let az_b = az.b_int[k]
    let az_a = az.a_int[k]
    let az_ik = az.inv_k_int[k]
    for j = 2; j < NY - 1; j = j + 1 {
      let ay_b = ay.b_int[j]
      let ay_a = ay.a_int[j]
      let ay_ik = ay.inv_k_int[j]
      let row = k * sz + j * sxy

      for i = 2; i < NX - 1; i = i + 1 {
        let idx = row + i

        // dvx/dx at (i, j, k)
        let vx_0 = g.vx[idx]
        let vx_m1 = g.vx[idx - 1]
        let vx_p1 = g.vx[idx + 1]
        let vx_m2 = g.vx[idx - 2]
        let dvxdx = inv_dh * (C1 * (vx_0 - vx_m1) + C2 * (vx_p1 - vx_m2))
        let psi_x = ax.b_int[i] * g.psi_vx_x[idx] + ax.a_int[i] * dvxdx
        g.psi_vx_x[idx] = psi_x

        // dvy/dy at (i, j, k)
        let vy_0 = g.vy[idx]
        let vy_m1 = g.vy[idx - sxy]
        let vy_p1 = g.vy[idx + sxy]
        let vy_m2 = g.vy[idx - 2 * sxy]
        let dvydy = inv_dh * (C1 * (vy_0 - vy_m1) + C2 * (vy_p1 - vy_m2))
        let psi_y = ay_b * g.psi_vy_y[idx] + ay_a * dvydy
        g.psi_vy_y[idx] = psi_y

        // dvz/dz at (i, j, k)
        let vz_0 = g.vz[idx]
        let vz_m1 = g.vz[idx - sz]
        let vz_p1 = g.vz[idx + sz]
        let vz_m2 = g.vz[idx - 2 * sz]
        let dvzdz = inv_dh * (C1 * (vz_0 - vz_m1) + C2 * (vz_p1 - vz_m2))
        let psi_z = az_b * g.psi_vz_z[idx] + az_a * dvzdz
        g.psi_vz_z[idx] = psi_z

        let div_v = (ax.inv_k_int[i] * dvxdx + psi_x) +
          (ay_ik * dvydy + psi_y) +
          (az_ik * dvzdz + psi_z)
        g.p[idx] = g.p[idx] - dt * g.kappa[idx] * div_v
      }
    }
  }
}
