fn rotate_vec(v : Vec3, tilt_x : Double, tilt_z : Double) -> Vec3 {
  let cx = @math.cos(tilt_x)
  let sx = @math.sin(tilt_x)
  let cz = @math.cos(tilt_z)
  let sz = @math.sin(tilt_z)
  // Rotate around X then Z
  let y1 = v.y * cx - v.z * sx
  let z1 = v.y * sx + v.z * cx
  let x2 = v.x * cz - y1 * sz
  let y2 = v.x * sz + y1 * cz
  Vec3::new(x2, y2, z1)
}

fn spawn_disk_galaxy(
  bodies : Array[Body],
  rng : Rng,
  center : Vec3,
  bulk_vel : Vec3,
  core_mass : Double,
  disk_count : Int,
  disk_radius : Double,
  tilt_x : Double,
  tilt_z : Double,
  spin_dir : Double,
  g_const : Double,
) -> Unit {
  bodies.push(Body::new(center, bulk_vel, core_mass))
  let star_mass = 0.015 * core_mass
  for i = 0; i < disk_count; i = i + 1 {
    let frac = (i.to_double() + 0.5) / disk_count.to_double()
    let r = 0.65 + frac * disk_radius + rng.next_range(-0.12, 0.12)
    let angle = rng.next_range(0.0, 2.0 * @math.PI)
    let z_off = rng.next_range(-0.18, 0.18)
    let local_pos = Vec3::new(r * @math.cos(angle), r * @math.sin(angle), z_off)
    // Circular orbital speed around core + enclosed disk mass
    let enclosed = core_mass + frac * star_mass * disk_count.to_double() * 0.5
    let v_circ = (g_const * enclosed / (r + 0.15)).sqrt() * spin_dir
    let local_vel = Vec3::new(-v_circ * @math.sin(angle), v_circ * @math.cos(angle), 0.0)
    let w_pos = center.add(rotate_vec(local_pos, tilt_x, tilt_z))
    let w_vel = bulk_vel.add(rotate_vec(local_vel, tilt_x, tilt_z))
    bodies.push(Body::new(w_pos, w_vel, star_mass))
  }
}

pub fn run_colliding_galaxies() -> SimSummary {
  let rng = Rng::new(0x1122334455667788UL)
  let bodies : Array[Body] = []
  let g_const = 1.0
  spawn_disk_galaxy(
    bodies,
    rng,
    Vec3::new(-6.5, -1.8, 0.6),
    Vec3::new(0.85, 0.25, -0.08),
    12.0,
    119,
    4.5,
    0.35,
    0.15,
    1.0,
    g_const,
  )
  spawn_disk_galaxy(
    bodies,
    rng,
    Vec3::new(6.5, 1.8, -0.6),
    Vec3::new(-0.85, -0.25, 0.08),
    10.0,
    119,
    4.0,
    -0.55,
    0.4,
    -1.0,
    g_const,
  )
  run_verlet_simulation(1, bodies, 18, 0.045, 0.55, 0.22, g_const)
}

pub fn run_plummer_cluster() -> SimSummary {
  let rng = Rng::new(0xCAFEBABE12345678UL)
  let n = 280
  let bodies : Array[Body] = []
  let a_scale = 2.4
  let total_mass = 24.0
  let m_part = total_mass / n.to_double()
  let g_const = 1.0

  let mut p_sum = Vec3::zero()
  for _i = 0; _i < n; _i = _i + 1 {
    let u = rng.next_range(0.02, 0.96)
    let r = a_scale / (@math.pow(u, -2.0 / 3.0) - 1.0).sqrt()
    let cos_t = rng.next_range(-1.0, 1.0)
    let sin_t = (1.0 - cos_t * cos_t).sqrt()
    let phi = rng.next_range(0.0, 2.0 * @math.PI)
    let pos = Vec3::new(
      r * sin_t * @math.cos(phi),
      r * sin_t * @math.sin(phi),
      r * cos_t,
    )
    let v_esc = (2.0 * g_const * total_mass / (r * r + a_scale * a_scale).sqrt()).sqrt()
    let v_mag = 0.52 * v_esc * rng.next_range(0.55, 0.95)
    let vc = rng.next_range(-1.0, 1.0)
    let vs = (1.0 - vc * vc).sqrt()
    let vp = rng.next_range(0.0, 2.0 * @math.PI)
    let vel = Vec3::new(
      v_mag * vs * @math.cos(vp),
      v_mag * vs * @math.sin(vp),
      v_mag * vc,
    )
    p_sum = p_sum.add(vel.scale(m_part))
    bodies.push(Body::new(pos, vel, m_part))
  }
  // Zero net linear momentum in center-of-momentum frame
  let v_shift = p_sum.scale(1.0 / total_mass)
  for i = 0; i < n; i = i + 1 {
    bodies[i].vel = bodies[i].vel.sub(v_shift)
  }

  run_verlet_simulation(2, bodies, 16, 0.04, 0.50, 0.25, g_const)
}

pub fn run_triple_binary_ring() -> SimSummary {
  let rng = Rng::new(0x9876543210FEDCBAUL)
  let bodies : Array[Body] = []
  let g_const = 1.0
  // Inner tight binary
  bodies.push(Body::new(Vec3::new(-0.8, 0.0, 0.0), Vec3::new(0.0, -1.35, 0.05), 8.0))
  bodies.push(Body::new(Vec3::new(0.8, 0.0, 0.0), Vec3::new(0.0, 1.35, -0.05), 8.0))
  // Outer perturber
  bodies.push(Body::new(Vec3::new(0.0, 6.2, 0.8), Vec3::new(-1.45, 0.0, -0.1), 4.0))

  // Planetesimal ring
  let ring_n = 177
  for i = 0; i < ring_n; i = i + 1 {
    let frac = i.to_double() / ring_n.to_double()
    let r = 2.8 + 4.2 * frac + rng.next_range(-0.1, 0.1)
    let angle = rng.next_range(0.0, 2.0 * @math.PI)
    let z = rng.next_range(-0.25, 0.25)
    let pos = Vec3::new(r * @math.cos(angle), r * @math.sin(angle), z)
    let v_circ = (g_const * 16.0 / r).sqrt()
    let vel = Vec3::new(-v_circ * @math.sin(angle), v_circ * @math.cos(angle), rng.next_range(-0.05, 0.05))
    bodies.push(Body::new(pos, vel, 0.02))
  }

  run_verlet_simulation(3, bodies, 20, 0.035, 0.45, 0.18, g_const)
}
