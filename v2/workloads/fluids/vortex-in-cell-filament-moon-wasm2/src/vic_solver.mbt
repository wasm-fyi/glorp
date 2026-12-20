///| Summary invariants of Lagrangian vortex wake simulation
pub struct VicDiagnostics {
  linear_impulse : Vec3
  angular_impulse : Vec3
  total_enstrophy : Double
  mean_speed : Double
}

///| Initialize a 4-bladed helicopter rotor helical tip-vortex filament wake
pub fn init_rotor_helical_wake(
  n_blades : Int,
  pts_per_blade : Int,
  radius : Double,
  pitch_dz : Double,
  gamma : Double,
) -> Array[VortexParticle] {
  let particles : Array[VortexParticle] = []
  let pi = 3.14159265358979323846
  let dtheta = 2.5 * pi / pts_per_blade.to_double()
  for b = 0; b < n_blades; b = b + 1 {
    let base_phi = (b.to_double() / n_blades.to_double()) * 2.0 * pi
    for k = 0; k < pts_per_blade; k = k + 1 {
      let th = base_phi + k.to_double() * dtheta
      let r_wake = radius * (1.0 - 0.12 * (1.0 - @math.exp(-0.2 * k.to_double())))
      let x = r_wake * @math.cos(th)
      let y = r_wake * @math.sin(th)
      let z = -pitch_dz * k.to_double() * dtheta
      // Tangent vector of helix * ds * gamma
      let tx = -r_wake * @math.sin(th) * dtheta
      let ty = r_wake * @math.cos(th) * dtheta
      let tz = -pitch_dz * dtheta
      let alpha = Vec3::new(tx * gamma, ty * gamma, tz * gamma)
      particles.push({
        pos: Vec3::new(x, y, z),
        alpha,
        sigma: 0.14,
      })
    }
  }
  particles
}

///| Initialize two coaxial vortex rings that undergo mutual leapfrogging
pub fn init_leapfrog_rings(
  n_per_ring : Int,
  radius : Double,
  z_sep : Double,
  gamma : Double,
) -> Array[VortexParticle] {
  let particles : Array[VortexParticle] = []
  let pi = 3.14159265358979323846
  let dth = 2.0 * pi / n_per_ring.to_double()
  for r = 0; r < 2; r = r + 1 {
    let z0 = if r == 0 { 0.0 } else { -z_sep }
    let rad = if r == 0 { radius } else { radius * 0.92 }
    for k = 0; k < n_per_ring; k = k + 1 {
      let th = k.to_double() * dth
      let x = rad * @math.cos(th)
      let y = rad * @math.sin(th)
      let ds = rad * dth
      let tx = -@math.sin(th) * ds * gamma
      let ty = @math.cos(th) * ds * gamma
      particles.push({
        pos: Vec3::new(x, y, z0),
        alpha: Vec3::new(tx, ty, 0.0),
        sigma: 0.12,
      })
    }
  }
  particles
}

///| Advance vortex particles by `steps` using RK2 midpoint integration
pub fn integrate_vic_rk2(
  particles : Array[VortexParticle],
  steps : Int,
  dt : Double,
  theta : Double,
  nu : Double,
) -> VicDiagnostics {
  let n = particles.length()
  let mut speed_acc = 0.0

  for _s = 0; _s < steps; _s = _s + 1 {
    // Stage 1
    let (k1_p, k1_a) = compute_vic_derivatives(particles, theta, nu)
    let mid_particles : Array[VortexParticle] = Array::makei(n, fn(i) {
      let p = particles[i]
      {
        pos: p.pos.add(k1_p[i].scale(0.5 * dt)),
        alpha: p.alpha.add(k1_a[i].scale(0.5 * dt)),
        sigma: p.sigma,
      }
    })

    // Stage 2 (midpoint)
    let (k2_p, k2_a) = compute_vic_derivatives(mid_particles, theta, nu)
    for i = 0; i < n; i = i + 1 {
      let p = particles[i]
      p.pos = p.pos.add(k2_p[i].scale(dt))
      p.alpha = p.alpha.add(k2_a[i].scale(dt))
      speed_acc = speed_acc + k2_p[i].norm()
    }
  }

  // Compute physical invariants: linear impulse, angular impulse, and enstrophy
  let mut lin_imp = Vec3::zero()
  let mut ang_imp = Vec3::zero()
  let mut enstrophy = 0.0
  for i = 0; i < n; i = i + 1 {
    let p = particles[i]
    let r_x_a = p.pos.cross(p.alpha)
    lin_imp = lin_imp.add(r_x_a.scale(0.5))
    ang_imp = ang_imp.add(p.pos.cross(r_x_a).scale(1.0 / 3.0))
    enstrophy = enstrophy + p.alpha.norm2()
  }

  {
    linear_impulse: lin_imp,
    angular_impulse: ang_imp,
    total_enstrophy: enstrophy,
    mean_speed: speed_acc / (n * steps).to_double(),
  }
}
