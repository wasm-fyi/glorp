// CSS cubic-bezier Newton-Raphson solver, discrete steps, and RK4 damped spring ODE

pub struct CubicBezier {
  x1 : Double
  y1 : Double
  x2 : Double
  y2 : Double
}

fn sample_bezier_x(t : Double, x1 : Double, x2 : Double) -> Double {
  let ax = 3.0 * x1 - 3.0 * x2 + 1.0
  let bx = 3.0 * x2 - 6.0 * x1
  let cx = 3.0 * x1
  ((ax * t + bx) * t + cx) * t
}

fn sample_bezier_dx(t : Double, x1 : Double, x2 : Double) -> Double {
  let ax = 3.0 * x1 - 3.0 * x2 + 1.0
  let bx = 3.0 * x2 - 6.0 * x1
  let cx = 3.0 * x1
  (3.0 * ax * t + 2.0 * bx) * t + cx
}

fn sample_bezier_y(t : Double, y1 : Double, y2 : Double) -> Double {
  let ay = 3.0 * y1 - 3.0 * y2 + 1.0
  let by = 3.0 * y2 - 6.0 * y1
  let cy = 3.0 * y1
  ((ay * t + by) * t + cy) * t
}

fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

pub fn CubicBezier::eval(self : CubicBezier, x : Double) -> Double {
  if x <= 0.0 {
    return 0.0
  }
  if x >= 1.0 {
    return 1.0
  }
  if abs_d(self.x1 - self.y1) < 1.0e-12 && abs_d(self.x2 - self.y2) < 1.0e-12 {
    return x
  }
  // Newton-Raphson starting at t = x
  let mut t = x
  for _i = 0; _i < 8; _i = _i + 1 {
    let err = sample_bezier_x(t, self.x1, self.x2) - x
    if abs_d(err) < 1.0e-7 {
      return sample_bezier_y(t, self.y1, self.y2)
    }
    let dx = sample_bezier_dx(t, self.x1, self.x2)
    if abs_d(dx) < 1.0e-6 {
      break
    }
    t = t - err / dx
  }
  // Guaranteed monotonic bisection fallback on [0, 1]
  let mut lo = 0.0
  let mut hi = 1.0
  t = x
  if t < lo {
    t = lo
  } else if t > hi {
    t = hi
  }
  for _i = 0; _i < 32; _i = _i + 1 {
    let xt = sample_bezier_x(t, self.x1, self.x2)
    if abs_d(xt - x) < 1.0e-7 {
      break
    }
    if x > xt {
      lo = t
    } else {
      hi = t
    }
    t = 0.5 * (lo + hi)
  }
  sample_bezier_y(t, self.y1, self.y2)
}

pub fn eval_steps(x : Double, count : Int, jump_start : Bool) -> Double {
  if x <= 0.0 {
    return if jump_start { 1.0 / count.to_double() } else { 0.0 }
  }
  if x >= 1.0 {
    return 1.0
  }
  let n = count.to_double()
  let step = (x * n).floor()
  let idx = if jump_start { step + 1.0 } else { step }
  let res = idx / n
  if res > 1.0 { 1.0 } else { res }
}

// Damped harmonic spring ODE: m * x'' + c * x' + k * (x - target) = 0
pub struct SpringState {
  mut pos : Double
  mut vel : Double
  mut target : Double
  stiffness : Double
  damping : Double
  mass : Double
}

pub fn SpringState::rk4_step(self : SpringState, dt : Double) -> Unit {
  let k = self.stiffness
  let c = self.damping
  let inv_m = 1.0 / self.mass
  let tgt = self.target
  let x = self.pos
  let v = self.vel

  let a1 = (k * (tgt - x) - c * v) * inv_m
  let v1 = v

  let x2 = x + 0.5 * dt * v1
  let v2 = v + 0.5 * dt * a1
  let a2 = (k * (tgt - x2) - c * v2) * inv_m

  let x3 = x + 0.5 * dt * v2
  let v3 = v + 0.5 * dt * a2
  let a3 = (k * (tgt - x3) - c * v3) * inv_m

  let x4 = x + dt * v3
  let v4 = v + dt * a3
  let a4 = (k * (tgt - x4) - c * v4) * inv_m

  self.pos = x + (dt / 6.0) * (v1 + 2.0 * v2 + 2.0 * v3 + v4)
  self.vel = v + (dt / 6.0) * (a1 + 2.0 * a2 + 2.0 * a3 + a4)
}
