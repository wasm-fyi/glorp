let pi_val : Double = 3.14159265358979323846

/// Noisy 2D dumbbell/bone boundary (120 samples with deterministic boundary perturbation)
pub fn sample_noisy_bone_2d() -> Array[Vec2] {
  let n = 120
  let pts : Array[Vec2] = []
  for i = 0; i < n; i = i + 1 {
    let t = 2.0 * pi_val * i.to_double() / n.to_double()
    let c = @math.cos(t)
    let s = @math.sin(t)
    let pinch = 1.0 - 0.55 * @math.cos(2.0 * t)
    let noise = 0.035 * @math.sin(19.0 * t) + 0.02 * @math.cos(31.0 * t)
    let rx = 2.8 * c
    let ry = (1.35 * pinch + noise) * s
    pts.push(Vec2::new(rx, ry))
  }
  pts
}

/// Noisy 2D 5-arm star/gear shape (140 samples)
pub fn sample_noisy_star_2d() -> Array[Vec2] {
  let n = 140
  let pts : Array[Vec2] = []
  for i = 0; i < n; i = i + 1 {
    let t = 2.0 * pi_val * i.to_double() / n.to_double()
    let r = 2.2 + 0.85 * @math.cos(5.0 * t) + 0.045 * @math.sin(29.0 * t)
    pts.push(Vec2::new(r * @math.cos(t), r * @math.sin(t)))
  }
  pts
}

/// 3D noisy peanut/capsule surface (72 samples) + implicit inside predicate
pub fn sample_peanut_3d() -> (Array[Vec3], (Vec3) -> Bool) {
  let pts : Array[Vec3] = []
  let golden_angle = 2.39996322972865332
  let n = 72
  for i = 0; i < n; i = i + 1 {
    let y = 1.0 - 2.0 * (i.to_double() + 0.5) / n.to_double()
    let r_ring = (1.0 - y * y).sqrt()
    let theta = golden_angle * i.to_double()
    let x = r_ring * @math.cos(theta)
    let z = r_ring * @math.sin(theta)
    // Peanut radial modulation along x-axis (stretch along y)
    let neck = 1.0 - 0.35 * (1.0 - y * y)
    let jitter = 0.025 * @math.sin(7.0 * theta + 5.0 * y)
    let rad = neck + jitter
    pts.push(Vec3::new(1.35 * rad * x, 2.4 * y, 1.35 * rad * z))
  }
  let inside_fn = fn(p : Vec3) -> Bool {
    let y = p.y / 2.4
    if y.abs() >= 0.98 {
      return false
    }
    let neck = 1.0 - 0.35 * (1.0 - y * y)
    let r_xz = (p.x * p.x + p.z * p.z).sqrt() / 1.35
    let r_max = (1.0 - y * y).sqrt() * neck
    r_xz < r_max * 0.95
  }
  (pts, inside_fn)
}
