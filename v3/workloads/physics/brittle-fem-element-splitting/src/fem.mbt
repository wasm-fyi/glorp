// ============================================================================
// Corotational Elasticity Finite Element Solver & Time Integrator
// ============================================================================

pub struct StepMetrics {
  elastic_energy : Double
  kinetic_energy : Double
  max_tet_stress : Double
  avg_tet_stress : Double
}

/// Evaluates corotational deformation gradients, Cauchy stress tensors,
/// elastic strain energies, and internal + Kelvin-Voigt damping nodal forces.
pub fn assemble_fem_forces(
  mesh : TetMesh,
  time : Double,
  ext_force : (Node, Double) -> Vec3,
) -> StepMetrics {
  let nn = mesh.nodes.length()
  for i = 0; i < nn; i = i + 1 {
    let nd = mesh.nodes[i]
    nd.force = ext_force(nd, time)
  }

  let lam = mesh.material.lambda
  let mu = mesh.material.mu
  let damp = mesh.material.damping

  let mut total_elastic = 0.0
  let mut max_stress = 0.0
  let mut sum_stress = 0.0
  let mut active_cnt = 0

  for tid = 0; tid < mesh.tets.length(); tid = tid + 1 {
    let tet = mesh.tets[tid]
    if !tet.active {
      continue
    }
    active_cnt = active_cnt + 1

    let nd0 = mesh.nodes[tet.n0]
    let nd1 = mesh.nodes[tet.n1]
    let nd2 = mesh.nodes[tet.n2]
    let nd3 = mesh.nodes[tet.n3]

    // Current shape matrix Ds = [x1-x0, x2-x0, x3-x0]
    let ds = Mat3::from_cols(
      nd1.pos.sub(nd0.pos),
      nd2.pos.sub(nd0.pos),
      nd3.pos.sub(nd0.pos),
    )

    // Deformation gradient F = Ds * Dm^{-1}
    let f_grad = ds.mul(tet.dm_inv)

    // Corotational polar extraction: F = R * S
    let rot = f_grad.polar_rotation(5)
    let rt = rot.transpose()
    let s_mat = rt.mul(f_grad)

    // Corotated linear strain eps = 0.5*(S + S^T) - I
    let eps : SymMat3 = {
      xx: s_mat.m00 - 1.0,
      yy: s_mat.m11 - 1.0,
      zz: s_mat.m22 - 1.0,
      xy: 0.5 * (s_mat.m01 + s_mat.m10),
      xz: 0.5 * (s_mat.m02 + s_mat.m20),
      yz: 0.5 * (s_mat.m12 + s_mat.m21),
    }

    // Corotated Cauchy stress sigma_hat = lambda * tr(eps) * I + 2 * mu * eps
    let tr_e = eps.trace()
    let lam_tr = lam * tr_e
    let sigma_hat : SymMat3 = {
      xx: lam_tr + 2.0 * mu * eps.xx,
      yy: lam_tr + 2.0 * mu * eps.yy,
      zz: lam_tr + 2.0 * mu * eps.zz,
      xy: 2.0 * mu * eps.xy,
      xz: 2.0 * mu * eps.xz,
      yz: 2.0 * mu * eps.yz,
    }

    // World-space Cauchy stress sigma = R * sigma_hat * R^T
    let world_sigma = sigma_hat.rotate(rot)
    tet.stress = world_sigma
    let eig = world_sigma.eigen()
    tet.max_principal = eig.l0
    if eig.l0 > max_stress {
      max_stress = eig.l0
    }
    if eig.l0 > 0.0 {
      sum_stress = sum_stress + eig.l0
    }

    // Elastic strain energy W = V0 * (0.5 * lambda * tr(eps)^2 + mu * ||eps||_F^2)
    let energy = tet.rest_vol *
      (0.5 * lam * tr_e * tr_e + mu * eps.frobenius_sq())
    tet.strain_energy = energy
    total_elastic = total_elastic + energy

    // First Piola-Kirchhoff stress P = R * sigma_hat
    let pk1 = rot.mul(sigma_hat.to_mat3())
    // Nodal force columns H = -V0 * P * Dm^{-T}
    let h_mat = pk1.mul(tet.dm_inv.transpose()).scale(-tet.rest_vol)
    let f1 = h_mat.col0()
    let f2 = h_mat.col1()
    let f3 = h_mat.col2()
    let f0 = f1.add(f2).add(f3).scale(-1.0)

    nd0.force = nd0.force.add(f0)
    nd1.force = nd1.force.add(f1)
    nd2.force = nd2.force.add(f2)
    nd3.force = nd3.force.add(f3)

    // Internal viscous strain-rate damping (damps high-frequency fracture shockwaves)
    if damp > 0.0 {
      let v_avg = nd0.vel
        .add(nd1.vel)
        .add(nd2.vel)
        .add(nd3.vel)
        .scale(0.25)
      let c_d = damp * tet.rest_vol * mu
      nd0.force = nd0.force.sub(nd0.vel.sub(v_avg).scale(c_d))
      nd1.force = nd1.force.sub(nd1.vel.sub(v_avg).scale(c_d))
      nd2.force = nd2.force.sub(nd2.vel.sub(v_avg).scale(c_d))
      nd3.force = nd3.force.sub(nd3.vel.sub(v_avg).scale(c_d))
    }
  }

  let avg_stress = if active_cnt > 0 {
    sum_stress / active_cnt.to_double()
  } else {
    0.0
  }
  {
    elastic_energy: total_elastic,
    kinetic_energy: 0.0,
    max_tet_stress: max_stress,
    avg_tet_stress: avg_stress,
  }
}

/// Symplectic Euler velocity + position update with optional velocity clamp
/// and ground contact plane.
pub fn integrate_symplectic(
  mesh : TetMesh,
  dt : Double,
  vel_damping : Double,
  floor_y : Double,
) -> Double {
  let mut kinetic = 0.0
  let decay = 1.0 - vel_damping * dt
  for i = 0; i < mesh.nodes.length(); i = i + 1 {
    let nd = mesh.nodes[i]
    if nd.fixed {
      nd.vel = Vec3::zero()
      continue
    }
    let inv_m = 1.0 / nd.mass
    let mut v = nd.vel.add(nd.force.scale(dt * inv_m)).scale(decay)
    // Cap extreme velocity spikes on tiny newly-split fragments for stability
    let speed = v.norm()
    if speed > 80.0 {
      v = v.scale(80.0 / speed)
    }
    let mut p = nd.pos.add(v.scale(dt))
    if p.y < floor_y {
      p = Vec3::new(p.x, floor_y, p.z)
      if v.y < 0.0 {
        v = Vec3::new(v.x * 0.85, -v.y * 0.25, v.z * 0.85)
      }
    }
    nd.vel = v
    nd.pos = p
    kinetic = kinetic + 0.5 * nd.mass * v.norm_sq()
  }
  kinetic
}
