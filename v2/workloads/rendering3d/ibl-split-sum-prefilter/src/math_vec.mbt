// 3D vector, RGB radiance, pure-MoonBit trig/log2, and Hammersley QMC utilities.

const PI : Double = 3.14159265358979323846
const HALF_PI : Double = 1.57079632679489661923

priv struct Vec3 {
  x : Double
  y : Double
  z : Double
}

priv struct Rgb {
  r : Double
  g : Double
  b : Double
}

fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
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

fn Vec3::norm(self : Vec3) -> Vec3 {
  let l2 = self.dot(self)
  if l2 <= 1.0e-24 {
    { x: 0.0, y: 1.0, z: 0.0 }
  } else {
    let inv = 1.0 / l2.sqrt()
    { x: self.x * inv, y: self.y * inv, z: self.z * inv }
  }
}

fn Rgb::zero() -> Rgb {
  { r: 0.0, g: 0.0, b: 0.0 }
}

fn Rgb::new(r : Double, g : Double, b : Double) -> Rgb {
  { r, g, b }
}

fn Rgb::add(self : Rgb, o : Rgb) -> Rgb {
  { r: self.r + o.r, g: self.g + o.g, b: self.b + o.b }
}

fn Rgb::scale(self : Rgb, s : Double) -> Rgb {
  { r: self.r * s, g: self.g * s, b: self.b * s }
}

fn Rgb::lerp(self : Rgb, o : Rgb, t : Double) -> Rgb {
  {
    r: self.r + (o.r - self.r) * t,
    g: self.g + (o.g - self.g) * t,
    b: self.b + (o.b - self.b) * t,
  }
}

fn Rgb::luminance(self : Rgb) -> Double {
  0.2126 * self.r + 0.7152 * self.g + 0.0722 * self.b
}

/// Pure-MoonBit (sin, cos) for angle = 2*PI*u where u in [0, 1] (zero host imports).
fn sincos_unit(u : Double) -> (Double, Double) {
  let frac = u - u.floor()
  // Map frac in [0, 1) into quadrant q in 0..3 and t in [-PI/4, PI/4]
  let qf = (frac * 4.0).floor()
  let q = qf.to_int() & 3
  let mut t = (frac - qf * 0.25) * (2.0 * PI)
  if t > 0.25 * PI {
    t = t - HALF_PI
  }
  let t2 = t * t
  let s_base = t * (1.0 + t2 * (-1.0 / 6.0 + t2 * (1.0 / 120.0 - t2 / 5040.0)))
  let c_base = 1.0 + t2 * (-0.5 + t2 * (1.0 / 24.0 - t2 / 720.0))
  // Wait: if frac*4 was shifted by qf*0.25, t is in [0, PI/2], let's compute directly via half-quadrant!
  let _ = s_base
  let _ = c_base
  // Exact quadrant mapping on frac in [0, 1):
  // octant = floor(frac * 8) in 0..7
  let oct = (frac * 8.0).floor().to_int() & 7
  let center = (oct.to_double() + 0.5) * 0.125
  let a = (frac - center) * (2.0 * PI)
  let _ = a
  // Simpler & exact: reduce frac into [0, 0.25] using quadrant symmetry
  let (s0, c0) = if frac < 0.25 {
    let x = frac * (2.0 * PI)
    let x2 = x * x
    (
      x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 / 362880.0)))),
      1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0 + x2 / 40320.0))),
    )
  } else if frac < 0.5 {
    let x = (0.5 - frac) * (2.0 * PI)
    let x2 = x * x
    (
      x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 / 362880.0)))),
      -(1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0 + x2 / 40320.0)))),
    )
  } else if frac < 0.75 {
    let x = (frac - 0.5) * (2.0 * PI)
    let x2 = x * x
    (
      -(x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 / 362880.0))))),
      -(1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0 + x2 / 40320.0)))),
    )
  } else {
    let x = (1.0 - frac) * (2.0 * PI)
    let x2 = x * x
    (
      -(x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 / 362880.0))))),
      1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0 + x2 / 40320.0))),
    )
  }
  let _ = q
  (s0, c0)
}

/// Pure-MoonBit log2(x) for x > 0 using IEEE-754 exponent extraction + atanh series.
fn log2_d(x : Double) -> Double {
  if x <= 1.0e-30 {
    return -100.0
  }
  let bits = x.reinterpret_as_uint64()
  let exp = ((bits >> 52) & 0x7FFUL).to_int() - 1023
  let mant_bits = (bits & 0x000FFFFFFFFFFFFFUL) | 0x3FF0000000000000UL
  let m = mant_bits.reinterpret_as_double() // in [1, 2)
  let y = (m - 1.0) / (m + 1.0)
  let y2 = y * y
  let ln_m = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 / 7.0)))
  exp.to_double() + ln_m * 1.4426950408889634
}

/// Van der Corput base-2 radical inverse for Hammersley QMC.
fn radical_inverse_vdc(bits_in : UInt) -> Double {
  let mut bits = (bits_in << 16) | (bits_in >> 16)
  bits = ((bits & 0x55555555U) << 1) | ((bits & 0xAAAAAAAAU) >> 1)
  bits = ((bits & 0x33333333U) << 2) | ((bits & 0xCCCCCCCCU) >> 2)
  bits = ((bits & 0x0F0F0F0FU) << 4) | ((bits & 0xF0F0F0F0U) >> 4)
  bits = ((bits & 0x00FF00FFU) << 8) | ((bits & 0xFF00FF00U) >> 8)
  bits.to_double() * 2.3283064365386963e-10
}

fn hammersley(i : Int, n : Int) -> (Double, Double) {
  (i.to_double() / n.to_double(), radical_inverse_vdc(i.reinterpret_as_uint()))
}

fn distribution_ggx(ndoth : Double, roughness : Double) -> Double {
  let a = roughness * roughness
  let a2 = a * a
  let ndoth2 = ndoth * ndoth
  let denom = ndoth2 * (a2 - 1.0) + 1.0
  a2 / (PI * denom * denom + 1.0e-12)
}

fn importance_sample_ggx(xi_x : Double, xi_y : Double, n : Vec3, roughness : Double) -> Vec3 {
  let a = roughness * roughness
  let cos_theta = ((1.0 - xi_y) / (1.0 + (a * a - 1.0) * xi_y)).max(0.0).sqrt()
  let sin_theta = (1.0 - cos_theta * cos_theta).max(0.0).sqrt()
  let (sin_phi, cos_phi) = sincos_unit(xi_x)

  let h_tan = Vec3::new(cos_phi * sin_theta, sin_phi * sin_theta, cos_theta)

  let up = if n.z.abs() < 0.999 {
    Vec3::new(0.0, 0.0, 1.0)
  } else {
    Vec3::new(1.0, 0.0, 0.0)
  }
  let tangent = up.cross(n).norm()
  let bitangent = n.cross(tangent)

  tangent.scale(h_tan.x).add(bitangent.scale(h_tan.y)).add(n.scale(h_tan.z)).norm()
}
