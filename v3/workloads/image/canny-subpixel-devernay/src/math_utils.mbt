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
  let ln2 = 0.69314718055994530942
  let k = m_round_i(xc / ln2)
  let r = xc - k.to_double() * ln2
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

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x ^ (x >> 32)
}
