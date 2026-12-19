pub struct CohesiveParams {
  young_modulus : Double
  poisson : Double
  thickness : Double
  bending_stiffness : Double
  sigma_crit : Double      // Dugdale yield / cohesive strength
  delta_plateau : Double   // Dugdale constant-traction opening plateau
  delta_fail : Double      // Critical crack-tip opening displacement (CTOD)
  shear_beta : Double      // Mixed-mode tangential coupling weight
  damping : Double
}

pub fn evaluate_cst_membrane_forces(mesh : ClothMesh, params : CohesiveParams) -> Double {
  let e_mod = params.young_modulus
  let nu = params.poisson
  let thick = params.thickness
  let c_factor = e_mod / (1.0 - nu * nu)
  let mut elastic_energy = 0.0

  for ti = 0; ti < mesh.tris.length(); ti = ti + 1 {
    let t = mesh.tris[ti]
    let x0 = mesh.verts[t.v0].pos
    let x1 = mesh.verts[t.v1].pos
    let x2 = mesh.verts[t.v2].pos

    let e1 = x1.sub(x0)
    let e2 = x2.sub(x0)
    let area_n = e1.cross(e2)
    let area_norm = area_n.norm()
    if area_norm < 1.0e-12 {
      continue
    }
    let t1 = e1.normalized()
    let n_cur = area_n.scale(1.0 / area_norm)
    let t2 = n_cur.cross(t1).normalized()
    t.world_t1 = t1
    t.world_t2 = t2

    // Deformed edge components in local co-rotational 2D frame
    let ds00 = e1.dot(t1)
    let ds10 = e1.dot(t2)
    let ds01 = e2.dot(t1)
    let ds11 = e2.dot(t2)

    // Deformation gradient F = Ds * Dm^-1 (2x2)
    let f00 = ds00 * t.inv_dm00 + ds01 * t.inv_dm10
    let f01 = ds00 * t.inv_dm01 + ds01 * t.inv_dm11
    let f10 = ds10 * t.inv_dm00 + ds11 * t.inv_dm10
    let f11 = ds10 * t.inv_dm01 + ds11 * t.inv_dm11

    // Linearized Cauchy strain in co-rotational frame: eps = 0.5 * (F + F^T) - I
    let exx = f00 - 1.0
    let eyy = f11 - 1.0
    let exy = 0.5 * (f01 + f10)

    // Isotropic plane-stress Hooke's law
    let sxx = c_factor * (exx + nu * eyy)
    let syy = c_factor * (eyy + nu * exx)
    let sxy = c_factor * (1.0 - nu) * exy
    let p_max = principal_stress_2d(sxx, syy, sxy)
    t.last_stress = { sxx, syy, sxy, principal_max: p_max }

    let vol = t.rest_area * thick
    elastic_energy = elastic_energy + 0.5 * vol * (sxx * exx + syy * eyy + 2.0 * sxy * exy)

    // Nodal forces: H = -vol * P * Dm^-T
    let p00 = sxx * t.inv_dm00 + sxy * t.inv_dm01
    let p01 = sxx * t.inv_dm10 + sxy * t.inv_dm11
    let p10 = sxy * t.inv_dm00 + syy * t.inv_dm01
    let p11 = sxy * t.inv_dm10 + syy * t.inv_dm11

    let f1 = t1.scale(-vol * p00).add(t2.scale(-vol * p10))
    let f2 = t1.scale(-vol * p01).add(t2.scale(-vol * p11))
    let f0 = f1.add(f2).scale(-1.0)

    mesh.verts[t.v0].force = mesh.verts[t.v0].force.add(f0)
    mesh.verts[t.v1].force = mesh.verts[t.v1].force.add(f1)
    mesh.verts[t.v2].force = mesh.verts[t.v2].force.add(f2)
  }

  // Dihedral hinge / edge spring stabilization across intact interior edges
  let kb = params.bending_stiffness
  for ei = 0; ei < mesh.edges.length(); ei = ei + 1 {
    let e = mesh.edges[ei]
    match e.state {
      Intact => {
        if e.he1 >= 0 {
          let he0 = mesh.half_edges[e.he0]
          let he1 = mesh.half_edges[e.he1]
          let opp0 = mesh.half_edges[he0.prev].vert
          let opp1 = mesh.half_edges[he1.prev].vert
          let p0 = mesh.verts[opp0].pos
          let p1 = mesh.verts[opp1].pos
          let r0 = mesh.verts[opp0].rest_pos
          let r1 = mesh.verts[opp1].rest_pos
          let rest_d = r1.sub(r0).norm()
          let d = p1.sub(p0)
          let len = d.norm()
          if len > 1.0e-10 {
            let f = d.scale(kb * (len - rest_d) / len)
            mesh.verts[opp0].force = mesh.verts[opp0].force.add(f)
            mesh.verts[opp1].force = mesh.verts[opp1].force.sub(f)
          }
        }
      }
      _ => ()
    }
  }

  elastic_energy
}

/// Checks intact interior edges for Dugdale cohesive nucleation and splits the
/// top-stressed edges into zero-thickness cohesive interface elements.
pub fn nucleate_cohesive_interfaces(
  mesh : ClothMesh,
  params : CohesiveParams,
  max_splits_per_step : Int,
) -> Int {
  let candidates : Array[(Double, Int)] = []
  for ei = 0; ei < mesh.edges.length(); ei = ei + 1 {
    let e = mesh.edges[ei]
    match e.state {
      Intact => {
        if e.he1 >= 0 {
          let t0 = mesh.tris[mesh.half_edges[e.he0].tri]
          let t1 = mesh.tris[mesh.half_edges[e.he1].tri]
          // Compute normal traction across the edge from average principal stress & edge-normal alignment
          let va = mesh.verts[mesh.half_edges[e.he0].vert].pos
          let vb = mesh.verts[mesh.half_edges[mesh.half_edges[e.he0].next].vert].pos
          let e_dir = vb.sub(va).normalized()
          let avg_p = 0.5 * (t0.last_stress.principal_max + t1.last_stress.principal_max)
          // Local normal component via stress tensor projection in t0's frame
          let tx = e_dir.dot(t0.world_t1)
          let ty = e_dir.dot(t0.world_t2)
          let nx = -ty
          let ny = tx
          let s_n = t0.last_stress.sxx * nx * nx + 2.0 * t0.last_stress.sxy * nx * ny + t0.last_stress.syy * ny * ny
          let eff_traction = max_d(s_n, 0.75 * avg_p)
          if eff_traction > params.sigma_crit {
            candidates.push((eff_traction, ei))
          }
        }
      }
      _ => ()
    }
  }

  if candidates.is_empty() {
    return 0
  }

  candidates.sort_by(fn(a, b) {
    if a.0 > b.0 { -1 } else if a.0 < b.0 { 1 } else { 0 }
  })

  let mut inserted = 0
  for i = 0; i < candidates.length(); i = i + 1 {
    if inserted >= max_splits_per_step {
      break
    }
    let eid = candidates[i].1
    if split_edge_half_edge_seam(mesh, eid, false) {
      inserted = inserted + 1
    }
  }
  inserted
}

/// Evaluates Dugdale cohesive traction-separation forces across all active
/// zero-thickness cohesive interface elements and debonds elements at delta >= delta_fail.
pub fn evaluate_cohesive_tractions(mesh : ClothMesh, params : CohesiveParams) -> Double {
  let mut cohesive_energy = 0.0
  let area_scale = params.thickness

  for ci = 0; ci < mesh.cohesive_elems.length(); ci = ci + 1 {
    let ce = mesh.cohesive_elems[ci]
    if !ce.active {
      continue
    }

    // Two integration points along the cohesive interface: (l0, r0) and (l1, r1)
    let pairs = [(ce.l0, ce.r0), (ce.l1, ce.r1)]
    let mut sum_delta = 0.0
    for k = 0; k < 2; k = k + 1 {
      let (li, ri) = pairs[k]
      if li == ri {
        continue
      }
      let gap = mesh.verts[ri].pos.sub(mesh.verts[li].pos)
      let delta = gap.norm()
      sum_delta = sum_delta + delta
    }
    let eff_delta = 0.5 * sum_delta
    if eff_delta > ce.max_delta {
      ce.max_delta = eff_delta
    }

    if ce.max_delta >= params.delta_fail {
      ce.damage = 1.0
      ce.active = false
      mesh.fully_torn = mesh.fully_torn + 1
      continue
    }

    // Dugdale traction-separation envelope:
    //   [0, delta_plateau]: constant yield traction sigma_crit
    //   [delta_plateau, delta_fail]: linear softening from sigma_crit to 0
    let traction_mag = if ce.max_delta <= params.delta_plateau {
      params.sigma_crit
    } else {
      let frac = (ce.max_delta - params.delta_plateau) / max_d(1.0e-9, params.delta_fail - params.delta_plateau)
      ce.damage = clamp_d(frac, 0.0, 1.0)
      params.sigma_crit * (1.0 - ce.damage)
    }

    let half_area = 0.5 * ce.rest_len * area_scale
    for k = 0; k < 2; k = k + 1 {
      let (li, ri) = pairs[k]
      if li == ri {
        continue
      }
      let gap = mesh.verts[ri].pos.sub(mesh.verts[li].pos)
      let dist = gap.norm()
      if dist > 1.0e-10 {
        let dir = gap.scale(1.0 / dist)
        // Smooth ramp near zero opening to avoid chattering before separation grows
        let ramp = clamp_d(dist / (0.15 * params.delta_plateau), 0.0, 1.0)
        let f_mag = traction_mag * ramp * half_area
        let f_vec = dir.scale(f_mag)
        mesh.verts[li].force = mesh.verts[li].force.add(f_vec)
        mesh.verts[ri].force = mesh.verts[ri].force.sub(f_vec)
        cohesive_energy = cohesive_energy + f_mag * dist
      }
    }
  }

  cohesive_energy
}
