const PI : Double = 3.14159265358979323846
const TWO_PI : Double = 6.28318530717958647692
const HALF_PI : Double = 1.57079632679489661923
const LN2 : Double = 0.69314718055994530942
const LN10 : Double = 2.30258509299404568402

fn m_abs(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

fn m_max(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn m_clamp(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

fn m_round_i(x : Double) -> Int {
  if x >= 0.0 { (x + 0.5).to_int() } else { (x - 0.5).to_int() }
}

fn m_exp(x : Double) -> Double {
  let xc = m_clamp(x, -40.0, 40.0)
  let k = m_round_i(xc / LN2)
  let r = xc - k.to_double() * LN2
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

fn m_ln(x : Double) -> Double {
  let mut v = m_max(x, 1.0e-12)
  let mut k = 0
  while v > 1.4142135623730951 {
    v = v * 0.5
    k = k + 1
  }
  while v < 0.7071067811865476 {
    v = v * 2.0
    k = k - 1
  }
  let y = (v - 1.0) / (v + 1.0)
  let y2 = y * y
  let series = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 * (1.0 / 9.0 + y2 / 11.0)))))
  series + k.to_double() * LN2
}

fn m_log10(x : Double) -> Double {
  m_ln(x) / LN10
}

fn m_pow10(x : Double) -> Double {
  m_exp(x * LN10)
}

fn m_sin(x : Double) -> Double {
  let mut t = x - (x / TWO_PI).floor() * TWO_PI
  if t > PI { t = t - TWO_PI }
  if t > HALF_PI {
    t = PI - t
  } else if t < -HALF_PI {
    t = -PI - t
  }
  let t2 = t * t
  t * (1.0 - t2 * (1.0 / 6.0 - t2 * (1.0 / 120.0 - t2 * (1.0 / 5040.0 - t2 / 362880.0))))
}

fn m_cos(x : Double) -> Double {
  m_sin(x + HALF_PI)
}

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x ^ (x >> 32)
}
