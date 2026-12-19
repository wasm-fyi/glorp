const PI : Double = 3.14159265358979323846
const TWO_PI : Double = 6.28318530717958647692

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn rand_unit(rng : UInt64) -> (UInt64, Double) {
  let next = splitmix64(rng)
  let mant = (next >> 11).to_double()
  (next, mant / 9007199254740992.0)
}

// Pure MoonBit deterministic range-reduced sin/cos (zero host math imports)
fn trig_sin_cos(angle : Double) -> (Double, Double) {
  let mut x = angle % TWO_PI
  if x > PI { x = x - TWO_PI }
  if x < -PI { x = x + TWO_PI }
  // Reduce to [-pi/2, pi/2]
  let mut sign_c = 1.0
  if x > 0.5 * PI {
    x = PI - x
    sign_c = -1.0
  } else if x < -0.5 * PI {
    x = -PI - x
    sign_c = -1.0
  }
  let x2 = x * x
  let s = x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0))))
  let c = sign_c * (1.0 - x2 / 2.0 * (1.0 - x2 / 12.0 * (1.0 - x2 / 30.0 * (1.0 - x2 / 56.0))))
  (s, c)
}

// Cloud 1: Non-convex C-shaped crescent point cloud
fn build_crescent_cloud() -> Array[Pt2] {
  let pts : Array[Pt2] = []
  let mut rng = 0x123456789ABCDEF0UL
  for i = 0; i < 120; i = i + 1 {
    let (r1, u1) = rand_unit(rng)
    let (r2, u2) = rand_unit(r1)
    rng = r2
    let theta = -0.78 * PI + 1.56 * PI * (i.to_double() / 120.0) + (u1 - 0.5) * 0.04
    let rad = 0.42 + 0.34 * u2
    let (s, c) = trig_sin_cos(theta)
    pts.push({ x: rad * c, y: rad * s })
  }
  pts
}

// Cloud 2: Annular ring with central interior cavity
fn build_annulus_cloud() -> Array[Pt2] {
  let pts : Array[Pt2] = []
  let mut rng = 0xCAFEBABEDEADBEEFUL
  for ring = 0; ring < 4; ring = ring + 1 {
    let r_base = 0.40 + ring.to_double() * 0.14
    let count = 30 + ring * 6
    for i = 0; i < count; i = i + 1 {
      let (r1, u1) = rand_unit(rng)
      let (r2, u2) = rand_unit(r1)
      rng = r2
      let theta = TWO_PI * (i.to_double() / count.to_double()) + 0.03 * (u1 - 0.5)
      let rad = r_base + 0.025 * (u2 - 0.5)
      let (s, c) = trig_sin_cos(theta)
      pts.push({ x: rad * c, y: rad * s })
    }
  }
  pts
}

// Cloud 3: Multi-cavity perforated disk (outer disk minus 2 interior holes)
fn build_perforated_plate_cloud() -> Array[Pt2] {
  let pts : Array[Pt2] = []
  let mut rng = 0xA5A55A5AF00DF00DUL
  let mut tried = 0
  while pts.length() < 150 && tried < 1200 {
    tried = tried + 1
    let (r1, u1) = rand_unit(rng)
    let (r2, u2) = rand_unit(r1)
    rng = r2
    let x = -1.0 + 2.0 * u1
    let y = -1.0 + 2.0 * u2
    let d_outer = x * x + y * y
    let d_h1 = (x + 0.42) * (x + 0.42) + y * y
    let d_h2 = (x - 0.42) * (x - 0.42) + y * y
    if d_outer <= 0.92 && d_h1 >= 0.075 && d_h2 >= 0.075 {
      pts.push({ x, y })
    }
  }
  pts
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL
  let alphas = [0.11, 0.16, 0.24, 0.40]

  let clouds = [
    build_crescent_cloud(),
    build_annulus_cloud(),
    build_perforated_plate_cloud(),
  ]

  for ci = 0; ci < clouds.length(); ci = ci + 1 {
    let pts = clouds[ci]
    let tris = delaunay_2d(pts)
    h = fnv1a_u64(h, tris.length().to_uint64())

    for ti = 0; ti < tris.length(); ti = ti + 4 {
      h = fnv1a_u64(h, tris[ti].r.reinterpret_as_uint64())
    }

    for ai = 0; ai < alphas.length(); ai = ai + 1 {
      let res = extract_alpha_shape(pts, tris, alphas[ai])
      h = fnv1a_u64(h, res.tri_count.to_uint64())
      h = fnv1a_u64(h, res.edge_count.to_uint64())
      h = fnv1a_u64(h, res.loop_count.to_uint64())
      h = fnv1a_u64(h, res.outer_loops.to_uint64())
      h = fnv1a_u64(h, res.hole_loops.to_uint64())
      h = fnv1a_u64(h, res.total_area.reinterpret_as_uint64())
      h = fnv1a_u64(h, res.total_perimeter.reinterpret_as_uint64())
    }
  }

  h
}
