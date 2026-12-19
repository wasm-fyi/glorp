///| Pure deterministic IEEE-754 math helpers (zero host imports)
pub let pi_val : Double = 3.141592653589793

pub fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

pub fn sin_d(x0 : Double) -> Double {
  let two_pi = 6.283185307179586
  let mut x = x0 % two_pi
  if x > pi_val {
    x = x - two_pi
  } else if x < -pi_val {
    x = x + two_pi
  }
  if x > pi_val * 0.5 {
    x = pi_val - x
  } else if x < -pi_val * 0.5 {
    x = -pi_val - x
  }
  let x2 = x * x
  let mut term = x
  let mut sum = x
  for k = 1; k <= 9; k = k + 1 {
    term = term * (-x2 / ((2 * k) * (2 * k + 1)).to_double())
    sum = sum + term
  }
  sum
}

pub fn cos_d(x : Double) -> Double {
  sin_d(x + pi_val * 0.5)
}

pub fn ln_d(x0 : Double) -> Double {
  if x0 <= 0.0 {
    return -50.0
  }
  let mut v = x0
  let mut e = 0
  while v >= 1.4142135623730951 {
    v = v * 0.5
    e = e + 1
  }
  while v < 0.7071067811865476 {
    v = v * 2.0
    e = e - 1
  }
  let t = (v - 1.0) / (v + 1.0)
  let t2 = t * t
  let mut term = t
  let mut sum = t
  for k = 1; k <= 12; k = k + 1 {
    term = term * t2
    sum = sum + term / (2 * k + 1).to_double()
  }
  2.0 * sum + e.to_double() * 0.6931471805599453
}

pub fn exp_d(x0 : Double) -> Double {
  let x = clamp_d(x0, -80.0, 80.0)
  let ln2 = 0.6931471805599453
  let k_float = (x / ln2 + (if x >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let mut k = k_float
  let r = x - k.to_double() * ln2
  let mut term = 1.0
  let mut sum = 1.0
  for i = 1; i <= 15; i = i + 1 {
    term = term * (r / i.to_double())
    sum = sum + term
  }
  while k > 0 {
    sum = sum * 2.0
    k = k - 1
  }
  while k < 0 {
    sum = sum * 0.5
    k = k + 1
  }
  sum
}

pub fn pow2_d(x : Double) -> Double {
  exp_d(x * 0.6931471805599453)
}

pub fn log2_d(x : Double) -> Double {
  ln_d(x) * 1.4426950408889634
}
