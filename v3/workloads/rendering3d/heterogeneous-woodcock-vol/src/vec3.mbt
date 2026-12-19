// 3D Vector, Orthonormal Basis, Henyey-Greenstein Phase, Procedural Noise & RNG

let pi : Double = 3.14159265358979323846
let inv_4pi : Double = 1.0 / (4.0 * pi)

struct Vec3 {
  x : Double
  y : Double
  z : Double
}

fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

fn Vec3::splat(v : Double) -> Vec3 {
  { x: v, y: v, z: v }
}

fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

fn Vec3::mul(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x * o.x, y: self.y * o.y, z: self.z * o.z }
}

fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

fn Vec3::neg(self : Vec3) -> Vec3 {
  { x: -self.x, y: -self.y, z: -self.z }
}

fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

fn Vec3::len(self : Vec3) -> Double {
  self.dot(self).sqrt()
}

fn Vec3::normalize(self : Vec3) -> Vec3 {
  let l = self.len()
  if l > 1.0e-12 {
    self.scale(1.0 / l)
  } else {
    { x: 0.0, y: 1.0, z: 0.0 }
  }
}

fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

fn min_d(a : Double, b : Double) -> Double {
  if a < b { a } else { b }
}

fn max_d(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

struct Rng {
  mut state : UInt64
}

fn Rng::new(seed : UInt64) -> Rng {
  { state: seed ^ 0x9E3779B97F4A7C15UL }
}

fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9E3779B97F4A7C15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn Rng::next_f64(self : Rng) -> Double {
  (self.next_u64() >> 11).to_double() * (1.0 / 9007199254740992.0)
}

fn Rng::next_open(self : Rng) -> Double {
  clamp_d(self.next_f64(), 1.0e-7, 0.999999)
}

// Henyey-Greenstein anisotropic phase function
fn eval_hg(cos_theta : Double, g : Double) -> Double {
  let g2 = g * g
  let denom = max_d(1.0 + g2 - 2.0 * g * cos_theta, 1.0e-5)
  inv_4pi * (1.0 - g2) / (denom * denom.sqrt())
}

// Importance-sample Henyey-Greenstein phase function around incoming direction `wi`
fn sample_hg(wi : Vec3, g : Double, u1 : Double, u2 : Double) -> Vec3 {
  let cos_t = if abs_d(g) < 1.0e-4 {
    1.0 - 2.0 * u1
  } else {
    let sqr = (1.0 - g * g) / (1.0 - g + 2.0 * g * u1)
    clamp_d((1.0 + g * g - sqr * sqr) / (2.0 * g), -1.0, 1.0)
  }
  let sin_t = max_d(0.0, 1.0 - cos_t * cos_t).sqrt()
  let phi = 2.0 * pi * u2

  // Duff orthonormal basis around wi
  let s = if wi.z >= 0.0 { 1.0 } else { -1.0 }
  let a = -1.0 / (s + wi.z)
  let b = wi.x * wi.y * a
  let t = Vec3::new(1.0 + s * wi.x * wi.x * a, s * b, -s * wi.x)
  let b_vec = Vec3::new(b, s + wi.y * wi.y * a, -wi.y)

  t.scale(sin_t * @math.cos(phi)).add(b_vec.scale(sin_t * @math.sin(phi))).add(wi.scale(cos_t)).normalize()
}

// Smooth 3D lattice value noise for procedural smoke/cloud plumes
fn hash3(ix : Int, iy : Int, iz : Int) -> Double {
  let mut n = ix.to_uint64() * 374761393UL + iy.to_uint64() * 668265263UL + iz.to_uint64() * 2147483647UL
  n = (n ^ (n >> 13)) * 1274126177UL
  ((n ^ (n >> 16)) & 0xFFFFUL).to_double() / 65535.0
}

fn value_noise3(p : Vec3) -> Double {
  let ix = @math.floor(p.x).to_int()
  let iy = @math.floor(p.y).to_int()
  let iz = @math.floor(p.z).to_int()
  let fx = p.x - ix.to_double()
  let fy = p.y - iy.to_double()
  let fz = p.z - iz.to_double()
  let ux = fx * fx * (3.0 - 2.0 * fx)
  let uy = fy * fy * (3.0 - 2.0 * fy)
  let uz = fz * fz * (3.0 - 2.0 * fz)

  let c000 = hash3(ix, iy, iz)
  let c100 = hash3(ix + 1, iy, iz)
  let c010 = hash3(ix, iy + 1, iz)
  let c110 = hash3(ix + 1, iy + 1, iz)
  let c001 = hash3(ix, iy, iz + 1)
  let c101 = hash3(ix + 1, iy, iz + 1)
  let c011 = hash3(ix, iy + 1, iz + 1)
  let c111 = hash3(ix + 1, iy + 1, iz + 1)

  let x00 = c000 * (1.0 - ux) + c100 * ux
  let x10 = c010 * (1.0 - ux) + c110 * ux
  let x01 = c001 * (1.0 - ux) + c101 * ux
  let x11 = c011 * (1.0 - ux) + c111 * ux

  let y0 = x00 * (1.0 - uy) + x10 * uy
  let y1 = x01 * (1.0 - uy) + x11 * uy
  y0 * (1.0 - uz) + y1 * uz
}

fn fbm3(p : Vec3) -> Double {
  let mut sum = 0.0
  let mut amp = 0.5
  let mut q = p
  for _o = 0; _o < 4; _o = _o + 1 {
    sum = sum + amp * value_noise3(q)
    q = Vec3::new(q.x * 2.03 + 1.7, q.y * 2.01 - 0.9, q.z * 2.05 + 2.3)
    amp = amp * 0.5
  }
  sum
}

// Blackbody temperature [0..1] -> warm incandescent fire color
fn blackbody_fire(temp : Double) -> Vec3 {
  if temp <= 0.02 {
    return Vec3::zero()
  }
  let t = clamp_d(temp, 0.0, 1.0)
  let r = 8.0 * t * t
  let g = 4.2 * t * t * t
  let b = 1.6 * t * t * t * t
  Vec3::new(r, g, b)
}
