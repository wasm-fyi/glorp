pub struct SimSummary {
  id : Int
  steps : Int
  body_count : Int
  kinetic : Double
  potential : Double
  momentum_norm : Double
  ang_momentum_norm : Double
  half_mass_radius : Double
  monopole_evals : Int
  direct_evals : Int
  pos_checksum : Double
}

fn compute_half_mass_radius(bodies : Array[Body], com : Vec3, total_mass : Double) -> Double {
  let n = bodies.length()
  let radii : Array[(Double, Double)] = Array::make(n, (0.0, 0.0))
  for i = 0; i < n; i = i + 1 {
    let r = bodies[i].pos.sub(com).norm()
    radii[i] = (r, bodies[i].mass)
  }
  radii.sort_by(fn(a, b) {
    if a.0 < b.0 { -1 } else if a.0 > b.0 { 1 } else { 0 }
  })
  let target = 0.5 * total_mass
  let mut acc_m = 0.0
  for i = 0; i < n; i = i + 1 {
    acc_m = acc_m + radii[i].1
    if acc_m >= target {
      return radii[i].0
    }
  }
  radii[n - 1].0
}

pub fn run_verlet_simulation(
  id : Int,
  bodies : Array[Body],
  steps : Int,
  dt : Double,
  theta : Double,
  eps : Double,
  g_const : Double,
) -> SimSummary {
  let stats = TreeStats::new()
  let root0 = build_octree(bodies, stats)
  let mut total_pot = evaluate_forces(root0, bodies, theta, eps, g_const, stats)
  let half_dt = 0.5 * dt

  // Kick-Drift-Kick Velocity-Verlet symplectic integrator
  for _step = 0; _step < steps; _step = _step + 1 {
    for i = 0; i < bodies.length(); i = i + 1 {
      let b = bodies[i]
      b.vel = b.vel.add(b.acc.scale(half_dt))
      b.pos = b.pos.add(b.vel.scale(dt))
    }
    let root = build_octree(bodies, stats)
    total_pot = evaluate_forces(root, bodies, theta, eps, g_const, stats)
    for i = 0; i < bodies.length(); i = i + 1 {
      let b = bodies[i]
      b.vel = b.vel.add(b.acc.scale(half_dt))
    }
  }

  let mut total_mass = 0.0
  let mut com = Vec3::zero()
  let mut kinetic = 0.0
  let mut lin_mom = Vec3::zero()
  let mut ang_mom = Vec3::zero()
  let mut pos_checksum = 0.0

  // Use deque as a sliding window over recent body momenta for trajectory signature
  let window : @deque.Deque[Double] = @deque.from_array([])

  for i = 0; i < bodies.length(); i = i + 1 {
    let b = bodies[i]
    total_mass = total_mass + b.mass
    com = com.add(b.pos.scale(b.mass))
    let v2 = b.vel.norm2()
    kinetic = kinetic + 0.5 * b.mass * v2
    let p_vec = b.vel.scale(b.mass)
    lin_mom = lin_mom.add(p_vec)
    ang_mom = ang_mom.add(b.pos.cross(p_vec))
    pos_checksum = pos_checksum + b.pos.x * 0.37 + b.pos.y * 0.61 + b.pos.z * 0.83
    window.push_back(v2)
    if window.length() > 16 {
      let _ = window.pop_front()
    }
  }
  while !window.is_empty() {
    match window.pop_front() {
      Some(v) => pos_checksum = pos_checksum + v * 0.01
      None => ()
    }
  }

  com = com.scale(1.0 / total_mass)
  let r_half = compute_half_mass_radius(bodies, com, total_mass)

  {
    id,
    steps,
    body_count: bodies.length(),
    kinetic,
    potential: total_pot,
    momentum_norm: lin_mom.norm(),
    ang_momentum_norm: ang_mom.norm(),
    half_mass_radius: r_half,
    monopole_evals: stats.monopole_evals,
    direct_evals: stats.direct_evals,
    pos_checksum,
  }
}
