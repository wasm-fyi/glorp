/// Integer AAN 8x8 Forward/Inverse DCT and BT.601 RGB <-> YCbCr 4:2:0 transforms.

const AAN_A1 : Int = 2896 // cos(4pi/16) * 4096
const AAN_A2 : Int = 2217 // (cos(2pi/16) - cos(6pi/16)) * 4096
const AAN_A3 : Int = 2896 // cos(4pi/16) * 4096
const AAN_A4 : Int = 5352 // (cos(2pi/16) + cos(6pi/16)) * 4096
const AAN_A5 : Int = 1567 // cos(6pi/16) * 4096

const IDCT_SQRT2 : Int = 5793  // sqrt(2) * 4096
const IDCT_C2P6 : Int = 7568   // 1.847759065 * 4096
const IDCT_C2M6 : Int = 4433   // 1.082392200 * 4096
const IDCT_NEG_C : Int = -10703 // -2.613125930 * 4096

// Orthonormal FDCT AAN post-scales in Q15: 1/(2*sqrt(2)) and 1/(4*cos(k*pi/16))
let fdct_aan_q15 : FixedArray[Int] = [
  11585, 8355, 8867, 9851, 11585, 14746, 21407, 41986,
]

// IDCT AAN pre-scales in Q12: (k == 0 ? 1.0 : cos(k*pi/16)*sqrt(2)) * 2*sqrt(2) * 4096
let idct_aan_q12 : FixedArray[Int] = [
  11585, 16069, 15137, 13623, 11585, 9102, 6270, 3196,
]

pub fn clamp_u8(x : Int) -> Int {
  if x < 0 {
    0
  } else if x > 255 {
    255
  } else {
    x
  }
}

fn round_div(num : Int, den : Int) -> Int {
  if num >= 0 {
    (num + (den >> 1)) / den
  } else {
    -(((-num) + (den >> 1)) / den)
  }
}

/// 2D integer AAN forward DCT + quantization into 64 natural-order DCT coefficients.
/// Input `block` holds 64 pixel samples in [0, 255]; level-shifts by -128 in-place via `work`.
pub fn fdct_quantize_8x8(
  block : FixedArray[Int],
  quant : FixedArray[Int],
  work : FixedArray[Int],
  out_q : FixedArray[Int]
) -> Unit {
  // Row pass (shift << 4 for fixed-point precision)
  for r = 0; r < 8; r = r + 1 {
    let base = r * 8
    let d0 = block[base + 0] - 128
    let d1 = block[base + 1] - 128
    let d2 = block[base + 2] - 128
    let d3 = block[base + 3] - 128
    let d4 = block[base + 4] - 128
    let d5 = block[base + 5] - 128
    let d6 = block[base + 6] - 128
    let d7 = block[base + 7] - 128

    let t0 = (d0 + d7) << 4
    let t7 = (d0 - d7) << 4
    let t1 = (d1 + d6) << 4
    let t6 = (d1 - d6) << 4
    let t2 = (d2 + d5) << 4
    let t5 = (d2 - d5) << 4
    let t3 = (d3 + d4) << 4
    let t4 = (d3 - d4) << 4

    let t10 = t0 + t3
    let t13 = t0 - t3
    let t11 = t1 + t2
    let t12 = t1 - t2

    work[base + 0] = t10 + t11
    work[base + 4] = t10 - t11
    let z1 = ((t12 + t13) * AAN_A1 + 2048) >> 12
    work[base + 2] = t13 + z1
    work[base + 6] = t13 - z1

    let u10 = t4 + t5
    let u11 = t5 + t6
    let u12 = t6 + t7
    let z5 = ((u10 - u12) * AAN_A5 + 2048) >> 12
    let z2 = ((u10 * AAN_A2 + 2048) >> 12) + z5
    let z4 = ((u12 * AAN_A4 + 2048) >> 12) + z5
    let z3 = (u11 * AAN_A3 + 2048) >> 12
    let z11 = t7 + z3
    let z13 = t7 - z3
    work[base + 5] = z13 + z2
    work[base + 3] = z13 - z2
    work[base + 1] = z11 + z4
    work[base + 7] = z11 - z4
  }

  // Column pass
  for c = 0; c < 8; c = c + 1 {
    let x0 = work[0 * 8 + c]
    let x1 = work[1 * 8 + c]
    let x2 = work[2 * 8 + c]
    let x3 = work[3 * 8 + c]
    let x4 = work[4 * 8 + c]
    let x5 = work[5 * 8 + c]
    let x6 = work[6 * 8 + c]
    let x7 = work[7 * 8 + c]

    let t0 = x0 + x7
    let t7 = x0 - x7
    let t1 = x1 + x6
    let t6 = x1 - x6
    let t2 = x2 + x5
    let t5 = x2 - x5
    let t3 = x3 + x4
    let t4 = x3 - x4

    let t10 = t0 + t3
    let t13 = t0 - t3
    let t11 = t1 + t2
    let t12 = t1 - t2

    work[0 * 8 + c] = t10 + t11
    work[4 * 8 + c] = t10 - t11
    let z1 = ((t12 + t13) * AAN_A1 + 2048) >> 12
    work[2 * 8 + c] = t13 + z1
    work[6 * 8 + c] = t13 - z1

    let u10 = t4 + t5
    let u11 = t5 + t6
    let u12 = t6 + t7
    let z5 = ((u10 - u12) * AAN_A5 + 2048) >> 12
    let z2 = ((u10 * AAN_A2 + 2048) >> 12) + z5
    let z4 = ((u12 * AAN_A4 + 2048) >> 12) + z5
    let z3 = (u11 * AAN_A3 + 2048) >> 12
    let z11 = t7 + z3
    let z13 = t7 - z3
    work[5 * 8 + c] = z13 + z2
    work[3 * 8 + c] = z13 - z2
    work[1 * 8 + c] = z11 + z4
    work[7 * 8 + c] = z11 - z4
  }

  // Apply AAN post-scales and quantize
  for v = 0; v < 8; v = v + 1 {
    let sv = fdct_aan_q15[v]
    for u = 0; u < 8; u = u + 1 {
      let idx = v * 8 + u
      let su = fdct_aan_q15[u]
      // raw * su * sv / (16 * 2^30) -> scale down carefully in Int64
      let prod = work[idx].to_int64() * su.to_int64() * sv.to_int64()
      let coeff = ((prod + (1L << 33)) >> 34).to_int()
      out_q[idx] = round_div(coeff, quant[idx])
    }
  }
}

/// Dequantize + 2D integer AAN inverse DCT -> clamped [0, 255] pixel block.
pub fn dequantize_idct_8x8(
  coeffs_q : FixedArray[Int],
  quant : FixedArray[Int],
  work : FixedArray[Int],
  out_px : FixedArray[Int]
) -> Unit {
  // Dequantize and apply column pre-scale
  for v = 0; v < 8; v = v + 1 {
    let sv = idct_aan_q12[v]
    for u = 0; u < 8; u = u + 1 {
      let idx = v * 8 + u
      let dq = coeffs_q[idx] * quant[idx]
      let p = (dq.to_int64() * idct_aan_q12[u].to_int64() * sv.to_int64()) >> 20
      work[idx] = p.to_int()
    }
  }

  // Row pass
  for r = 0; r < 8; r = r + 1 {
    let base = r * 8
    let w0 = work[base + 0]
    let w1 = work[base + 1]
    let w2 = work[base + 2]
    let w3 = work[base + 3]
    let w4 = work[base + 4]
    let w5 = work[base + 5]
    let w6 = work[base + 6]
    let w7 = work[base + 7]

    let t10 = w0 + w4
    let t11 = w0 - w4
    let t13 = w2 + w6
    let t12 = (((w2 - w6) * IDCT_SQRT2 + 2048) >> 12) - t13
    let t0 = t10 + t13
    let t3 = t10 - t13
    let t1 = t11 + t12
    let t2 = t11 - t12

    let z13 = w5 + w3
    let z10 = w5 - w3
    let z11 = w1 + w7
    let z12 = w1 - w7

    let t7 = z11 + z13
    let t11o = ((z11 - z13) * IDCT_SQRT2 + 2048) >> 12
    let z5 = ((z10 + z12) * IDCT_C2P6 + 2048) >> 12
    let t10o = ((z12 * IDCT_C2M6 + 2048) >> 12) - z5
    let t12o = ((z10 * IDCT_NEG_C + 2048) >> 12) + z5
    let t6 = t12o - t7
    let t5 = t11o - t6
    let t4 = t10o + t5

    work[base + 0] = t0 + t7
    work[base + 1] = t1 + t6
    work[base + 2] = t2 + t5
    work[base + 3] = t3 - t4
    work[base + 4] = t3 + t4
    work[base + 5] = t2 - t5
    work[base + 6] = t1 - t6
    work[base + 7] = t0 - t7
  }

  // Column pass + final shift & level-shift +128
  for c = 0; c < 8; c = c + 1 {
    let w0 = work[0 * 8 + c]
    let w1 = work[1 * 8 + c]
    let w2 = work[2 * 8 + c]
    let w3 = work[3 * 8 + c]
    let w4 = work[4 * 8 + c]
    let w5 = work[5 * 8 + c]
    let w6 = work[6 * 8 + c]
    let w7 = work[7 * 8 + c]

    let t10 = w0 + w4
    let t11 = w0 - w4
    let t13 = w2 + w6
    let t12 = (((w2 - w6) * IDCT_SQRT2 + 2048) >> 12) - t13
    let t0 = t10 + t13
    let t3 = t10 - t13
    let t1 = t11 + t12
    let t2 = t11 - t12

    let z13 = w5 + w3
    let z10 = w5 - w3
    let z11 = w1 + w7
    let z12 = w1 - w7

    let t7 = z11 + z13
    let t11o = ((z11 - z13) * IDCT_SQRT2 + 2048) >> 12
    let z5 = ((z10 + z12) * IDCT_C2P6 + 2048) >> 12
    let t10o = ((z12 * IDCT_C2M6 + 2048) >> 12) - z5
    let t12o = ((z10 * IDCT_NEG_C + 2048) >> 12) + z5
    let t6 = t12o - t7
    let t5 = t11o - t6
    let t4 = t10o + t5

    // Pre-scale had *2*sqrt(2) twice (/2^20 instead of /2^24 -> net factor 2^7 = 128 * 8? Wait: 2^12 * 2^12 / 2^20 = 2^4 = 16; *8 = 128; *8 = 1024 -> >> 10)
    let r0 = ((t0 + t7 + 512) >> 10) + 128
    let r1 = ((t1 + t6 + 512) >> 10) + 128
    let r2 = ((t2 + t5 + 512) >> 10) + 128
    let r3 = ((t3 - t4 + 512) >> 10) + 128
    let r4 = ((t3 + t4 + 512) >> 10) + 128
    let r5 = ((t2 - t5 + 512) >> 10) + 128
    let r6 = ((t1 - t6 + 512) >> 10) + 128
    let r7 = ((t0 - t7 + 512) >> 10) + 128

    out_px[0 * 8 + c] = clamp_u8(r0)
    out_px[1 * 8 + c] = clamp_u8(r1)
    out_px[2 * 8 + c] = clamp_u8(r2)
    out_px[3 * 8 + c] = clamp_u8(r3)
    out_px[4 * 8 + c] = clamp_u8(r4)
    out_px[5 * 8 + c] = clamp_u8(r5)
    out_px[6 * 8 + c] = clamp_u8(r6)
    out_px[7 * 8 + c] = clamp_u8(r7)
  }
}
