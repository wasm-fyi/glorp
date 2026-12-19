///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

///|
fn hash_f64(h : UInt64, x : Double) -> UInt64 {
  let scaled = x * 1000000.0
  let clamped = if scaled > 1.0e15 {
    1.0e15
  } else if scaled < -1.0e15 {
    -1.0e15
  } else {
    scaled
  }
  fnv_mix(h, clamped.round().to_int64().reinterpret_as_uint64())
}

///|
fn hash_particles(h_in : UInt64, particles : Array[VortexParticle]) -> UInt64 {
  let mut h = h_in
  for i = 0; i < particles.length(); i = i + 1 {
    let p = particles[i]
    h = hash_f64(h, p.pos.x)
    h = hash_f64(h, p.pos.y)
    h = hash_f64(h, p.pos.z)
    h = hash_f64(h, p.alpha.x)
    h = hash_f64(h, p.alpha.y)
    h = hash_f64(h, p.alpha.z)
  }
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Case 1: 4-bladed helicopter rotor helical tip-vortex wake (160 particles)
  let rotor = init_rotor_helical_wake(4, 40, 1.8, 0.22, 1.4)
  let d1 = integrate_vic_rk2(rotor, 7, 0.025, 0.65, 0.002)
  h = hash_f64(h, d1.linear_impulse.z)
  h = hash_f64(h, d1.angular_impulse.z)
  h = hash_f64(h, d1.total_enstrophy)
  h = hash_f64(h, d1.mean_speed)
  h = hash_particles(h, rotor)

  // Case 2: Coaxial leapfrogging vortex rings (144 particles)
  let rings = init_leapfrog_rings(72, 1.5, 0.45, 2.2)
  let d2 = integrate_vic_rk2(rings, 8, 0.03, 0.60, 0.0015)
  h = hash_f64(h, d2.linear_impulse.z)
  h = hash_f64(h, d2.angular_impulse.x)
  h = hash_f64(h, d2.total_enstrophy)
  h = hash_f64(h, d2.mean_speed)
  h = hash_particles(h, rings)

  h
}
