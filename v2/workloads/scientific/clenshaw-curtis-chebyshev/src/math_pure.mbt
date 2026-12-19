// Pure IEEE-754 transcendental helpers (zero host imports)
const PI : Double = 3.14159265358979323846
const TWO_PI : Double = 6.28318530717958647692
const HALF_PI : Double = 1.57079632679489661923
const LN2 : Double = 0.69314718055994530942

fn sin_cos(x_in : Double) -> (Double, Double) {
  let k = (x_in / TWO_PI + (if x_in >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let mut x = x_in - k.to_double() * TWO_PI
  let mut sign_s = 1.0
  let mut sign_c = 1.0
  if x > PI {
    x = x - TWO_PI
  } else if x < -PI {
    x = x + TWO_PI
  }
  if x < 0.0 {
    x = -x
    sign_s = -1.0
  }
  if x > HALF_PI {
    x = PI - x
    sign_c = -1.0
  }
  let swap = x > 0.7853981633974483
  let t = if swap { HALF_PI - x } else { x }
  let t2 = t * t
  let s_poly = t * (
    1.0 +
    t2 * (
      -0.166666666666666324348 +
      t2 * (
        0.00833333333332248946124 +
        t2 * (
          -0.000198412698298579493134 +
          t2 * (0.00000275573137070700676789 - 0.0000000250507602534068634195 * t2)
        )
      )
    )
  )
  let c_poly = 1.0 +
    t2 * (
      -0.5 +
      t2 * (
        0.0416666666666666643537 +
        t2 * (
          -0.00138888888888888874208 +
          t2 * (
            0.0000248015873015870233005 +
            t2 * (-0.000000275573192239858906526 + 0.00000000208767569878680989792 * t2)
          )
        )
      )
    )
  if swap {
    (sign_s * c_poly, sign_c * s_poly)
  } else {
    (sign_s * s_poly, sign_c * c_poly)
  }
}

fn fast_sin(x : Double) -> Double {
  let (s, _) = sin_cos(x)
  s
}

fn fast_cos(x : Double) -> Double {
  let (_, c) = sin_cos(x)
  c
}

fn fast_exp(x_in : Double) -> Double {
  if x_in < -700.0 {
    return 0.0
  }
  let kf = x_in / LN2
  let k = (kf + (if kf >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let r = x_in - k.to_double() * LN2
  let mut term = 1.0
  let mut sum = 1.0
  for i = 1; i <= 16; i = i + 1 {
    term = term * r / i.to_double()
    sum = sum + term
  }
  let mut pow2 = 1.0
  if k > 0 {
    for _i = 0; _i < k; _i = _i + 1 {
      pow2 = pow2 * 2.0
    }
  } else if k < 0 {
    for _i = 0; _i < -k; _i = _i + 1 {
      pow2 = pow2 * 0.5
    }
  }
  sum * pow2
}

fn fast_log1p(x : Double) -> Double {
  // Series via atanh transform: ln(1+x) = 2 * sum y^(2k+1)/(2k+1), y = x / (2 + x)
  let mut v = 1.0 + x
  let mut k = 0
  while v >= 1.5 {
    v = v * 0.5
    k = k + 1
  }
  while v < 0.75 {
    v = v * 2.0
    k = k - 1
  }
  let u = v - 1.0
  let y = u / (2.0 + u)
  let y2 = y * y
  let mut term = y
  let mut sum = y
  for i = 1; i <= 12; i = i + 1 {
    term = term * y2
    sum = sum + term / (2 * i + 1).to_double()
  }
  2.0 * sum + k.to_double() * LN2
}
