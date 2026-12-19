// ============================================================================
// Dynamic Rigid-Body Voronoi Fracture Scenarios
//   1. Supported Concrete Beam under Heavy Striker Impact
//   2. Stacked Masonry Pillar under Oblique Impact (Cascading Shatter)
//   3. High-Speed Brittle Rotor Collision against Rigid Anvil
// ============================================================================

pub struct ScenarioStats {
  id : Int
  alive_bodies : Int
  shatter_events : Int
  total_shards : Int
  islands_built : Int
  mass_err : Double
  momentum_err : Double
  kinetic_energy : Double
  pos_digest : Double
}

fn collect_stats(id : Int, world : RigidWorld) -> ScenarioStats {
  let mut alive = 0
  let mut ke = 0.0
  let mut pos_acc = 0.0
  for i = 0; i < world.bodies.length(); i = i + 1 {
    let b = world.bodies[i]
    if !b.alive {
      continue
    }
    alive = alive + 1
    if !b.is_static {
      ke = ke + 0.5 * b.mass * b.vel.norm_sq()
      let r = b.rot.to_mat3()
      let i_world = r.mul(b.inv_inertia_local.inverse_sym()).mul(r.transpose())
      ke = ke + 0.5 * b.omega.dot(i_world.mul_vec(b.omega))
      let w = ((i % 11) + 1).to_double() * 0.05
      pos_acc = pos_acc + (b.pos.x * 1.3 + b.pos.y * 1.7 + b.pos.z * 2.1) * w
    }
  }
  {
    id,
    alive_bodies: alive,
    shatter_events: world.shatter_events,
    total_shards: world.total_shards_spawned,
    islands_built: world.total_islands_built,
    mass_err: world.total_mass_err,
    momentum_err: world.total_momentum_err,
    kinetic_energy: ke,
    pos_digest: pos_acc,
  }
}

/// Scenario 1: Simply supported structural beam struck centrally by heavy projectile.
pub fn run_beam_impact_scenario() -> ScenarioStats {
  let policy = fn(b : RigidBody, imp : Double) -> Int {
    if b.generation >= 2 || b.mass < 0.15 {
      0
    } else if imp > b.fracture_threshold {
      if b.generation == 0 { 10 } else { 5 }
    } else {
      0
    }
  }
  let world = RigidWorld::new(0x51a77e1201UL, Vec3::new(0.0, -9.81, 0.0), policy)

  // Two rigid end piers supporting the beam
  ignore(world.add_body(RigidBody::new_static_box(0, 0.35, 0.6, 0.6, Vec3::new(-1.5, 0.6, 0.0), 0.3, 0.6)))
  ignore(world.add_body(RigidBody::new_static_box(1, 0.35, 0.6, 0.6, Vec3::new(1.5, 0.6, 0.0), 0.3, 0.6)))

  // Brittle concrete beam resting across piers
  let beam = RigidBody::new_dynamic(
    2,
    ConvexPoly::from_box(1.85, 0.22, 0.32),
    Vec3::new(0.0, 1.43, 0.0),
    Vec3::zero(),
    Vec3::zero(),
    2400.0,
    0.2,
    0.55,
    380.0,
    0,
  )
  ignore(world.add_body(beam))

  // Dense steel impactor dropped from above with high downward velocity
  let striker = RigidBody::new_dynamic(
    3,
    ConvexPoly::from_box(0.26, 0.26, 0.26),
    Vec3::new(0.08, 2.15, 0.02),
    Vec3::new(0.25, -14.5, 0.1),
    Vec3::new(1.2, -0.4, 2.5),
    7800.0,
    0.45,
    0.4,
    1.0e9,
    0,
  )
  ignore(world.add_body(striker))

  for _step = 0; _step < 55; _step = _step + 1 {
    world.step(1.0 / 90.0, 8)
  }
  collect_stats(1, world)
}

/// Scenario 2: Stacked 3-block pillar hit obliquely by a kinetic battering wedge.
pub fn run_pillar_cascade_scenario() -> ScenarioStats {
  let policy = fn(b : RigidBody, imp : Double) -> Int {
    if b.generation >= 2 || b.mass < 0.2 {
      0
    } else if imp > b.fracture_threshold || b.accumulated_impulse > b.fracture_threshold * 1.45 {
      if b.generation == 0 { 8 } else { 4 }
    } else {
      0
    }
  }
  let world = RigidWorld::new(0x9a11a4c0deUL, Vec3::new(0.0, -9.81, 0.0), policy)

  for layer = 0; layer < 3; layer = layer + 1 {
    let y = 0.45 + layer.to_double() * 0.905
    let blk = RigidBody::new_dynamic(
      layer,
      ConvexPoly::from_box(0.45, 0.45, 0.45),
      Vec3::new(0.0, y, 0.0),
      Vec3::zero(),
      Vec3::zero(),
      2100.0,
      0.15,
      0.65,
      520.0,
      0,
    )
    ignore(world.add_body(blk))
  }

  // Heavy oblique ram
  let ram = RigidBody::new_dynamic(
    10,
    ConvexPoly::from_box(0.35, 0.28, 0.28),
    Vec3::new(-1.05, 1.35, 0.04),
    Vec3::new(16.0, -1.2, 0.4),
    Vec3::new(0.0, 2.0, -1.5),
    7500.0,
    0.5,
    0.35,
    1.0e9,
    0,
  )
  ignore(world.add_body(ram))

  for _step = 0; _step < 60; _step = _step + 1 {
    world.step(1.0 / 90.0, 8)
  }
  collect_stats(2, world)
}

/// Scenario 3: Spinning brittle ceramic slab colliding against an angled rigid anvil.
pub fn run_spinning_rotor_scenario() -> ScenarioStats {
  let policy = fn(b : RigidBody, imp : Double) -> Int {
    if b.generation >= 1 || b.mass < 0.1 {
      0
    } else if imp > b.fracture_threshold {
      12
    } else {
      0
    }
  }
  let world = RigidWorld::new(0x70704f7ac7UL, Vec3::new(0.0, -9.81, 0.0), policy)

  ignore(world.add_body(RigidBody::new_static_box(0, 0.4, 0.55, 0.8, Vec3::new(0.95, 0.55, 0.0), 0.4, 0.45)))

  let rotor = RigidBody::new_dynamic(
    1,
    ConvexPoly::from_box(0.65, 0.18, 0.55),
    Vec3::new(-0.35, 1.15, 0.0),
    Vec3::new(11.5, 0.8, 0.0),
    Vec3::new(0.5, 8.5, -4.0),
    3100.0,
    0.3,
    0.4,
    310.0,
    0,
  )
  ignore(world.add_body(rotor))

  for _step = 0; _step < 50; _step = _step + 1 {
    world.step(1.0 / 90.0, 8)
  }
  collect_stats(3, world)
}
