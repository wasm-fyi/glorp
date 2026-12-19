/// Pure IEEE-754 math helpers and deterministic PRNG (zero host imports).

const NEG_INF : Double = -1.0e300
const LN2 : Double = 0.693147180559945309417232121458176568
const INV_LN2 : Double = 1.442695040888963407359924681001892137

/// Pure minimax polynomial exp(x) with range reduction x = k * ln(2) + r.
pub fn pure_exp(x : Double) -> Double {
  if x < -708.0 {
    return 0.0
  }
  if x > 709.0 {
    return 1.0e308
  }
  let kf = (x * INV_LN2 + (if x >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let k = kf.to_double()
  // High-precision range reduction using Cody-Waite split of ln(2)
  let r = (x - k * 0.69314718036912381649) - k * 1.90821492927058770002e-10
  // Degree-9 Taylor/Horner approximation on |r| <= ln(2)/2
  let p = 1.0 +
    r * (
      1.0 +
      r * (
        0.5 +
        r * (
          0.16666666666666666 +
          r * (
            0.041666666666666664 +
            r * (
              0.008333333333333333 +
              r * (
                0.001388888888888889 +
                r * (
                  0.0001984126984126984 +
                  r * (0.0000248015873015873 + r * 2.7557319223985893e-6)
                )
              )
            )
          )
        )
      )
    )
  // Scale by 2^kf via IEEE-754 exponent bits
  let exp_bits = (kf + 1023).to_uint64() << 52
  p * exp_bits.reinterpret_as_double()
}

/// Pure natural logarithm ln(x) via IEEE-754 exponent extraction + atanh series.
pub fn pure_ln(x : Double) -> Double {
  if x <= 0.0 {
    return NEG_INF
  }
  let bits = x.reinterpret_as_uint64()
  let exp_raw = ((bits >> 52) & 0x7FFUL).to_int()
  let k = exp_raw - 1023
  // Normalize mantissa into [sqrt(0.5), sqrt(2))
  let mant_bits = (bits & 0x000FFFFFFFFFFFFFUL) | 0x3FF0000000000000UL
  let mut m = mant_bits.reinterpret_as_double()
  let mut kd = k.to_double()
  if m > 1.4142135623730951 {
    m = m * 0.5
    kd = kd + 1.0
  }
  // ln(m) = 2 * (u + u^3/3 + u^5/5 + ...), u = (m - 1) / (m + 1)
  let u = (m - 1.0) / (m + 1.0)
  let u2 = u * u
  let poly = 1.0 +
    u2 * (
      0.3333333333333333 +
      u2 * (
        0.2 +
        u2 * (
          0.14285714285714285 +
          u2 * (
            0.1111111111111111 +
            u2 * (
              0.09090909090909091 +
              u2 * (0.07692307692307693 + u2 * 0.06666666666666667)
            )
          )
        )
      )
    )
  kd * LN2 + 2.0 * u * poly
}

pub fn log_sum_exp(arr : FixedArray[Double], offset : Int, count : Int) -> Double {
  let mut max_v = NEG_INF
  for i = 0; i < count; i = i + 1 {
    let v = arr[offset + i]
    if v > max_v {
      max_v = v
    }
  }
  if max_v <= -1.0e250 {
    return NEG_INF
  }
  let mut sum = 0.0
  for i = 0; i < count; i = i + 1 {
    let v = arr[offset + i]
    if v > -1.0e250 {
      sum = sum + pure_exp(v - max_v)
    }
  }
  max_v + pure_ln(sum)
}

pub fn mix64(x_in : UInt64) -> UInt64 {
  let mut x = x_in + 0x9E3779B97F4A7C15UL
  x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9UL
  x = (x ^ (x >> 27)) * 0x94D049BB133111EBUL
  x ^ (x >> 31)
}

pub fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

pub fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let s = x * scale
  let r = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  r.reinterpret_as_uint64()
}
