// 3D Vector, Bessel I0, Hair Coordinate Conversions & Deterministic RNG

let pi : Double = 3.14159265358979323846
let inv_pi : Double = 1.0 / pi
let sqrt_2pi : Double = 2.5066282746310005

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

fn sin_from_cos(c : Double) -> Double {
  max_d(0.0, 1.0 - c * c).sqrt()
}

// Modified Bessel function of the first kind I_0(x) (Abramowitz & Stegun / PBRT v4)
fn bessel_i0(x_in : Double) -> Double {
  let x = abs_d(x_in)
  if x < 3.75 {
    let t = (x / 3.75) * (x / 3.75)
    1.0 + t * (3.5156229 + t * (3.0899424 + t * (1.2067492 + t * (0.2659732 + t * (0.0360768 + t * 0.0045813)))))
  } else {
    let t = 3.75 / x
    let poly = 0.39894228 + t * (0.01328592 + t * (0.00225319 + t * (-0.00157565 + t * (0.00916281 + t * (-0.02057706 + t * (0.02635537 + t * (-0.01647633 + t * 0.00392377)))))))
    @math.exp(x) / x.sqrt() * poly
  }
}

// Numerically stable log(I_0(x)) for large x in longitudinal Mp lobe
fn log_bessel_i0(x_in : Double) -> Double {
  let x = abs_d(x_in)
  if x > 12.0 {
    x + 0.5 * (-@math.ln(2.0 * pi * x) + 1.0 / (8.0 * x))
  } else {
    @math.ln(bessel_i0(x))
  }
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
