const PI : Double = 3.14159265358979323846
const LN2 : Double = 0.69314718055994530942

fn fast_exp(x_in : Double) -> Double {
  if x_in < -700.0 {
    return 0.0
  }
  if x_in > 700.0 {
    return 1.0e300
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

fn pow_pos(base : Double, exp_i : Int) -> Double {
  let mut r = 1.0
  for _i = 0; _i < exp_i; _i = _i + 1 {
    r = r * base
  }
  r
}
