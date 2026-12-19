// ============================================================================
// Relativistic Doppler Beaming Accretion Disk & Lensed Sky Shader
// ============================================================================

/// Shades an equatorial accretion disk hit with Keplerian orbital velocity,
/// gravitational redshift, g^4 relativistic Doppler beaming, and blackbody RGB.
pub fn shade_doppler_disk(
  metric : BlackHoleMetric,
  hit_pos : Vec3,
  ray_dir : Vec3,
  turbulence_fn : (Double, Double) -> Double,
) -> (Double, Double, Double) {
  let r = (hit_pos.x * hit_pos.x + hit_pos.z * hit_pos.z).sqrt()
  let phi = @math.atan2(hit_pos.z, hit_pos.x)

  // Prograde Keplerian orbital velocity tangent in XZ plane
  let omega_k = metric.mass.sqrt() / (@math.pow(r, 1.5) + metric.spin_a * metric.mass.sqrt())
  let v_orb = clamp_d(omega_k * r, 0.0, 0.72)
  // Tangent direction (-sin(phi), 0, cos(phi))
  let tan_dir = Vec3::new(-hit_pos.z / (r + 1.0e-12), 0.0, hit_pos.x / (r + 1.0e-12))

  // Relativistic Lorentz factor & Doppler + gravitational shift factor g
  let gamma = 1.0 / (1.0 - v_orb * v_orb).sqrt()
  // Photon travels from observer to disk, so photon propagation to observer is -ray_dir
  let cos_theta = tan_dir.dot(ray_dir.scale(-1.0))
  let grav_red = (clamp_d(1.0 - 2.0 * metric.mass / r, 0.04, 1.0)).sqrt()
  let g = grav_red / (gamma * (1.0 - v_orb * cos_theta))

  // Novikov-Thorne temperature profile with spiral magneto-rotational rings
  let t_norm = clamp_d(
    (1.0 - (metric.disk_inner / r).sqrt()) / @math.pow(r / metric.disk_inner, 0.75),
    0.0,
    1.0,
  )
  let spiral = turbulence_fn(r, phi)
  let intensity = clamp_d(@math.pow(g, 3.8) * (0.25 + 1.15 * t_norm) * spiral, 0.0, 6.0)

  // Map shifted temperature to warm-orange / white-blue relativistic palette
  let temp_shift = clamp_d(g * (0.6 + 0.5 * t_norm), 0.2, 2.2)
  let red = clamp_d(intensity * (1.15 - 0.12 * temp_shift), 0.0, 1.0)
  let green = clamp_d(intensity * (0.48 + 0.32 * temp_shift), 0.0, 1.0)
  let blue = clamp_d(intensity * (0.14 + 0.52 * temp_shift * temp_shift), 0.0, 1.0)
  (red, green, blue)
}

/// Shades lensed background sky + Einstein-ring glow around photon sphere.
pub fn shade_lensed_sky(
  metric : BlackHoleMetric,
  exit_dir : Vec3,
  min_radius : Double,
) -> (Double, Double, Double) {
  let u = 0.5 + @math.atan2(exit_dir.z, exit_dir.x) * 0.15915494309189535
  let v = 0.5 + exit_dir.y * 0.5
  let band = @math.exp(-18.0 * (exit_dir.y - 0.15 * exit_dir.x) * (exit_dir.y - 0.15 * exit_dir.x))
  let cell_x = (u * 36.0).floor()
  let cell_y = (v * 24.0).floor()
  let star_hash = @math.sin(cell_x * 12.9898 + cell_y * 78.233) * 43758.5453
  let frac = star_hash - star_hash.floor()
  let star = if frac > 0.965 { (frac - 0.965) * 24.0 } else { 0.0 }

  // Photon ring enhancement for grazing rays near 3M
  let photon_ring = @math.exp(-2.8 * abs_d(min_radius - 3.0 * metric.mass)) * 0.28

  let r = clamp_d(0.04 + 0.14 * band + star + photon_ring * 0.9, 0.0, 1.0)
  let g = clamp_d(0.05 + 0.18 * band + star * 0.92 + photon_ring * 0.72, 0.0, 1.0)
  let b = clamp_d(0.11 + 0.34 * band + star * 1.15 + photon_ring * 1.05, 0.0, 1.0)
  (r, g, b)
}
