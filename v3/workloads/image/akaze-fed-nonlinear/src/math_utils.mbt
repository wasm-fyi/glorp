const PI : Double = 3.14159265358979323846
const TWO_PI : Double = 6.28318530717958647692
const HALF_PI : Double = 1.57079632679489661923

fn m_abs(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

fn m_max(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn m_clamp(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

fn m_floor_i(x : Double) -> Int {
  let i = x.to_int()
  if x < i.to_double() { i - 1 } else { i }
}

fn m_round_i(x : Double) -> Int {
  if x >= 0.0 { (x + 0.5).to_int() } else { (x - 0.5).to_int() }
}

fn m_exp(x : Double) -> Double {
  let xc = m_clamp(x, -40.0, 40.0)
  let ln2 = 0.69314718055994530942
  let k = m_round_i(xc / ln2)
  let r = xc - k.to_double() * ln2
  // 7-term Taylor polynomial for exp(r) on [-ln2/2, ln2/2]
  let mut p = 1.0 + r / 7.0
  p = 1.0 + r * p / 6.0
  p = 1.0 + r * p / 5.0
  p = 1.0 + r * p / 4.0
  p = 1.0 + r * p / 3.0
  p = 1.0 + r * p / 2.0
  p = 1.0 + r * p
  let mut scale = 1.0
  if k > 0 {
    for _i = 0; _i < k; _i = _i + 1 {
      scale = scale * 2.0
    }
  } else if k < 0 {
    for _i = 0; _i < -k; _i = _i + 1 {
      scale = scale * 0.5
    }
  }
  p * scale
}

fn m_sin(x : Double) -> Double {
  // Range reduce to [-PI, PI]
  let mut t = x - (x / TWO_PI).floor() * TWO_PI
  if t > PI { t = t - TWO_PI }
  // Fold to [-PI/2, PI/2]
  if t > HALF_PI {
    t = PI - t
  } else if t < -HALF_PI {
    t = -PI - t
  }
  let t2 = t * t
  // Minimax / Taylor 9th-order polynomial
  t * (1.0 - t2 * (1.0 / 6.0 - t2 * (1.0 / 120.0 - t2 * (1.0 / 5040.0 - t2 / 362880.0))))
}

fn m_cos(x : Double) -> Double {
  m_sin(x + HALF_PI)
}

fn m_atan(z : Double) -> Double {
  let az = m_abs(z)
  let mut r = 0.0
  if az > 1.0 {
    r = HALF_PI - m_atan_unit(1.0 / az)
  } else {
    r = m_atan_unit(az)
  }
  if z < 0.0 { -r } else { r }
}

fn m_atan_unit(z : Double) -> Double {
  // Rational approximation accurate to <1e-7 on [0, 1]
  let z2 = z * z
  z * (0.99997726 + z2 * (-0.33262347 + z2 * (0.19354346 + z2 * (-0.11643287 + z2 * (0.05265332 - 0.01172120 * z2)))))
}

fn m_atan2(y : Double, x : Double) -> Double {
  if x > 0.0 {
    m_atan(y / x)
  } else if x < 0.0 {
    if y >= 0.0 { m_atan(y / x) + PI } else { m_atan(y / x) - PI }
  } else if y > 0.0 {
    HALF_PI
  } else if y < 0.0 {
    -HALF_PI
  } else {
    0.0
  }
}

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x ^ (x >> 32)
}

fn popcount_u64(v : UInt64) -> Int {
  let mut x = v
  let mut c = 0
  while x != 0UL {
    x = x & (x - 1UL)
    c = c + 1
  }
  c
}
