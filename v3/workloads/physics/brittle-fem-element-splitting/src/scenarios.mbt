// ============================================================================
// Dynamic Brittle Fracture Simulation Scenarios
//   1. Notched Ceramic Bar under Uniaxial Tension (Mode-I Cleavage)
//   2. Brittle Glass Plate under Central Projectile Impact (Radial Cracking)
//   3. Cantilever Beam under Combined Bending & Torsion (Mixed Mode-I/III)
// ============================================================================

pub struct ScenarioResult {
  id : Int
  nodes_split : Int
  tets_subdivided : Int
  edges_cut : Int
  active_tets : Int
  total_nodes : Int
  crack_area : Double
  fragments : FragmentStats
  peak_stress : Double
  final_elastic : Double
  final_kinetic : Double
  pos_checksum : Double
}

fn summarize_scenario(
  id : Int,
  mesh : TetMesh,
  peak_stress : Double,
  final_elastic : Double,
  final_kinetic : Double,
) -> ScenarioResult {
  let frags = mesh.analyze_fragments()
  let mut pos_acc = 0.0
  for i = 0; i < mesh.nodes.length(); i = i + 1 {
    let p = mesh.nodes[i].pos
    let w = (i % 13 + 1).to_double() * 0.01
    pos_acc = pos_acc + (p.x * 1.1 + p.y * 1.7 + p.z * 2.3) * w
  }
  {
    id,
    nodes_split: mesh.nodes_split,
    tets_subdivided: mesh.tets_subdivided,
    edges_cut: mesh.edges_cut,
    active_tets: mesh.active_tet_count(),
    total_nodes: mesh.nodes.length(),
    crack_area: mesh.crack_area,
    fragments: frags,
    peak_stress,
    final_elastic,
    final_kinetic,
    pos_checksum: pos_acc,
  }
}

/// Scenario 1: Notched brittle ceramic bar pulled axially from both ends.
pub fn run_notched_tensile_bar() -> ScenarioResult {
  let mat = Material::new(22000.0, 0.24, 2.4, 950.0, 0.008)
  let nx = 8
  let ny = 3
  let nz = 3
  // Carve a central top notch to concentrate Mode-I tensile stress
  let keep_cell = fn(ix : Int, iy : Int, _iz : Int) -> Bool {
    !(ix == 4 && iy == 2)
  }
  let is_fixed = fn(ix : Int, _iy : Int, _iz : Int) -> Bool { ix == 0 }

  let mesh = build_box_tet_mesh(
    nx, ny, nz, 1.6, 0.45, 0.45, mat, keep_cell, is_fixed,
  )

  // Typed fracture criterion: combines separation-tensor principal eigenvalue
  // with local mean tensile stress, slightly weakened near notch root.
  let criterion = fn(
    nd : Node,
    zeta : SymMat3,
    mean_sig : Double,
  ) -> Double {
    let eig = zeta.eigen()
    let notch_boost = if abs_d(nd.rest_pos.x) < 0.22 { 1.15 } else { 1.0 }
    (eig.l0 * 4.5 + mean_sig * 0.65) * notch_boost
  }

  let ext_force = fn(nd : Node, time : Double) -> Vec3 {
    let ramp = clamp_d(time / 0.012, 0.0, 1.0)
    if nd.rest_pos.x > 0.65 {
      Vec3::new(320.0 * ramp, -4.0 * nd.mass, 0.0)
    } else {
      Vec3::new(0.0, -4.0 * nd.mass, 0.0)
    }
  }

  let dt = 0.00045
  let mut peak_stress = 0.0
  let mut last_elastic = 0.0
  let mut last_kinetic = 0.0

  for step = 0; step < 48; step = step + 1 {
    let t = step.to_double() * dt
    let m = assemble_fem_forces(mesh, t, ext_force)
    if m.max_tet_stress > peak_stress {
      peak_stress = m.max_tet_stress
    }
    last_elastic = m.elastic_energy
    last_kinetic = integrate_symplectic(mesh, dt, 1.2, -2.0)

    if step >= 4 && step % 2 == 0 {
      let _ = propagate_cracks(mesh, 4, 2, criterion)
    }
  }

  summarize_scenario(1, mesh, peak_stress, last_elastic, last_kinetic)
}

/// Scenario 2: Clamped brittle glass plate struck by a high-velocity central impactor.
pub fn run_impact_glass_plate() -> ScenarioResult {
  let mat = Material::new(18000.0, 0.22, 2.5, 820.0, 0.007)
  let nx = 6
  let ny = 2
  let nz = 6
  let keep_cell = fn(_ix : Int, _iy : Int, _iz : Int) -> Bool { true }
  // Clamp outer perimeter edges
  let is_fixed = fn(ix : Int, _iy : Int, iz : Int) -> Bool {
    ix == 0 || ix == nx || iz == 0 || iz == nz
  }

  let mesh = build_box_tet_mesh(
    nx, ny, nz, 1.2, 0.22, 1.2, mat, keep_cell, is_fixed,
  )

  // Impart initial localized impact velocity to central top nodes
  for i = 0; i < mesh.nodes.length(); i = i + 1 {
    let nd = mesh.nodes[i]
    let r2 = nd.rest_pos.x * nd.rest_pos.x + nd.rest_pos.z * nd.rest_pos.z
    if !nd.fixed && r2 < 0.09 {
      nd.vel = Vec3::new(0.0, -24.0 * (1.0 - r2 * 8.0), 0.0)
    }
  }

  let criterion = fn(
    _nd : Node,
    zeta : SymMat3,
    mean_sig : Double,
  ) -> Double {
    let eig = zeta.eigen()
    eig.l0 * 5.2 + mean_sig * 0.55
  }

  let ext_force = fn(nd : Node, time : Double) -> Vec3 {
    let r2 = nd.rest_pos.x * nd.rest_pos.x + nd.rest_pos.z * nd.rest_pos.z
    if time < 0.004 && r2 < 0.08 {
      Vec3::new(0.0, -420.0, 0.0)
    } else {
      Vec3::new(0.0, -9.81 * nd.mass, 0.0)
    }
  }

  let dt = 0.0004
  let mut peak_stress = 0.0
  let mut last_elastic = 0.0
  let mut last_kinetic = 0.0

  for step = 0; step < 44; step = step + 1 {
    let t = step.to_double() * dt
    let m = assemble_fem_forces(mesh, t, ext_force)
    if m.max_tet_stress > peak_stress {
      peak_stress = m.max_tet_stress
    }
    last_elastic = m.elastic_energy
    last_kinetic = integrate_symplectic(mesh, dt, 1.5, -2.5)

    if step >= 3 && step % 2 == 0 {
      let _ = propagate_cracks(mesh, 5, 2, criterion)
    }
  }

  summarize_scenario(2, mesh, peak_stress, last_elastic, last_kinetic)
}

/// Scenario 3: Cantilever beam subjected to combined transverse bending and twisting torque.
pub fn run_bending_torsion_beam() -> ScenarioResult {
  let mat = Material::new(20000.0, 0.25, 2.3, 900.0, 0.009)
  let nx = 8
  let ny = 3
  let nz = 3
  let keep_cell = fn(_ix : Int, _iy : Int, _iz : Int) -> Bool { true }
  let is_fixed = fn(ix : Int, _iy : Int, _iz : Int) -> Bool { ix == 0 }

  let mesh = build_box_tet_mesh(
    nx, ny, nz, 1.5, 0.42, 0.42, mat, keep_cell, is_fixed,
  )

  let criterion = fn(
    _nd : Node,
    zeta : SymMat3,
    mean_sig : Double,
  ) -> Double {
    let eig = zeta.eigen()
    let shear_term = abs_d(eig.l0 - eig.l2) * 0.25
    eig.l0 * 4.8 + mean_sig * 0.5 + shear_term
  }

  let ext_force = fn(nd : Node, time : Double) -> Vec3 {
    let ramp = clamp_d(time / 0.01, 0.0, 1.0)
    if nd.rest_pos.x > 0.52 {
      // Downward bending force + twisting torque couple around X axis
      let fy = -220.0 * ramp - 180.0 * ramp * nd.rest_pos.z
      let fz = 180.0 * ramp * nd.rest_pos.y
      Vec3::new(0.0, fy, fz)
    } else {
      Vec3::new(0.0, -9.81 * nd.mass, 0.0)
    }
  }

  let dt = 0.00045
  let mut peak_stress = 0.0
  let mut last_elastic = 0.0
  let mut last_kinetic = 0.0

  for step = 0; step < 46; step = step + 1 {
    let t = step.to_double() * dt
    let m = assemble_fem_forces(mesh, t, ext_force)
    if m.max_tet_stress > peak_stress {
      peak_stress = m.max_tet_stress
    }
    last_elastic = m.elastic_energy
    last_kinetic = integrate_symplectic(mesh, dt, 1.4, -2.5)

    if step >= 5 && step % 2 == 0 {
      let _ = propagate_cracks(mesh, 4, 2, criterion)
    }
  }

  summarize_scenario(3, mesh, peak_stress, last_elastic, last_kinetic)
}
