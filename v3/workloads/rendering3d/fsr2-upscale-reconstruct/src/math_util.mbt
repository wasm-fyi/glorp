// Math, Color Spaces (YCoCg), Halton Jitter & Lanczos-2 Kernels

let pi : Double = 3.14159265358979323846

struct Color3 {
  r : Double
  g : Double
  b : Double
}

fn Color3::new(r : Double, g : Double, b : Double) -> Color3 {
  { r, g, b }
}

fn Color3::zero() -> Color3 {
  { r: 0.0, g: 0.0, b: 0.0 }
}

fn Color3::add(self : Color3, o : Color3) -> Color3 {
  { r: self.r + o.r, g: self.g + o.g, b: self.b + o.b }
}

fn Color3::sub(self : Color3, o : Color3) -> Color3 {
  { r: self.r - o.r, g: self.g - o.g, b: self.b - o.b }
}

fn Color3::mul(self : Color3, o : Color3) -> Color3 {
  { r: self.r * o.r, g: self.g * o.g, b: self.b * o.b }
}

fn Color3::scale(self : Color3, s : Double) -> Color3 {
  { r: self.r * s, g: self.g * s, b: self.b * s }
}

fn Color3::lerp(self : Color3, o : Color3, t : Double) -> Color3 {
  self.scale(1.0 - t).add(o.scale(t))
}

fn Color3::luma(self : Color3) -> Double {
  0.2126 * self.r + 0.7152 * self.g + 0.0722 * self.b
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

fn Color3::clamp(self : Color3, lo : Color3, hi : Color3) -> Color3 {
  {
    r: clamp_d(self.r, lo.r, hi.r),
    g: clamp_d(self.g, lo.g, hi.g),
    b: clamp_d(self.b, lo.b, hi.b),
  }
}

fn Color3::min(self : Color3, o : Color3) -> Color3 {
  { r: min_d(self.r, o.r), g: min_d(self.g, o.g), b: min_d(self.b, o.b) }
}

fn Color3::max(self : Color3, o : Color3) -> Color3 {
  { r: max_d(self.r, o.r), g: max_d(self.g, o.g), b: max_d(self.b, o.b) }
}

fn rgb_to_ycocg(c : Color3) -> Color3 {
  let co = c.r - c.b
  let tmp = c.b + co * 0.5
  let cg = c.g - tmp
  let y = tmp + cg * 0.5
  { r: y, g: co, b: cg }
}

fn ycocg_to_rgb(c : Color3) -> Color3 {
  let tmp = c.r - c.b * 0.5
  let g = c.b + tmp
  let b = tmp - c.g * 0.5
  let r = b + c.g
  { r: max_d(r, 0.0), g: max_d(g, 0.0), b: max_d(b, 0.0) }
}

// Halton sequence in [-0.5, 0.5] for FSR2 sub-pixel camera jitter
fn halton_jitter(index : Int, base : Int) -> Double {
  let mut f = 1.0
  let mut r = 0.0
  let mut i = index + 1
  while i > 0 {
    f = f / base.to_double()
    r = r + f * (i % base).to_double()
    i = i / base
  }
  r - 0.5
}

// FSR2 Lanczos-2 reconstruction kernel (a = 2.0)
fn lanczos2(x_in : Double) -> Double {
  let x = abs_d(x_in)
  if x >= 2.0 {
    return 0.0
  }
  if x < 1.0e-5 {
    return 1.0
  }
  let px = pi * x
  let px2 = px * 0.5
  (@math.sin(px) / px) * (@math.sin(px2) / px2)
}

// Fast rational approximate Lanczos2 (used in FSR2 inner loops, accurate to ~1e-3)
fn lanczos2_approx(x2_in : Double) -> Double {
  let x2 = min_d(x2_in, 4.0)
  let a = 0.4 * x2 - 1.0
  let b = 0.25 * x2 - 1.0
  let w = 1.5625 * b * b - 0.5625
  w * a * a
}
