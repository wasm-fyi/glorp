fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn poly_sin(x_in : Double) -> Double {
  // Wrap to [-pi, pi] using pure IEEE-754 arithmetic
  let pi = 3.141592653589793
  let two_pi = 6.283185307179586
  let mut x = x_in - (x_in / two_pi).floor() * two_pi
  if x > pi {
    x = x - two_pi
  }
  let x2 = x * x
  // 9th-order minimax/Taylor sine approximation
  x * (1.0 - x2 * (0.16666666666666666 - x2 * (0.008333333333333333 - x2 * (0.0001984126984126984 - x2 * 0.000002755731922398589))))
}

fn fill_3d_block(
  regime : Int,
  bx : Int,
  by : Int,
  bz : Int,
  fblock : FixedArray[Double],
) -> Unit {
  for z = 0; z < 4; z = z + 1 {
    let fz = ((bz * 4 + z).to_double() / 16.0) * 2.0 - 1.0
    for y = 0; y < 4; y = y + 1 {
      let fy = ((by * 4 + y).to_double() / 16.0) * 2.0 - 1.0
      for x = 0; x < 4; x = x + 1 {
        let fx = ((bx * 4 + x).to_double() / 16.0) * 2.0 - 1.0
        let idx = z * 16 + y * 4 + x
        if regime == 0 {
          // Smooth 3D harmonic + radial inverse-quadratic plume
          let r2 = (fx - 0.25) * (fx - 0.25) + (fy + 0.15) * (fy + 0.15) + (fz - 0.1) * (fz - 0.1)
          let plume = 8.0 / (1.0 + 6.0 * r2)
          let wave = 1.75 * poly_sin(fx * 2.5 + fy * 1.7) * poly_sin(fz * 2.1 + 0.4)
          fblock[idx] = plume + wave
        } else {
          // Piecewise gradient + high-frequency anisotropic shear
          let plane = 3.5 * fx - 2.25 * fy + 1.8 * fz
          let r = (fx * fx + fy * fy + fz * fz + 0.08).sqrt()
          let mod_val = 2.4 * poly_sin(r * 7.5) / (1.0 + 2.0 * r)
          fblock[idx] = if fx + fy > 0.3 { plane + mod_val } else { -0.5 * plane + mod_val }
        }
      }
    }
  }
}

fn verify_kat() -> Bool {
  // Constant & linear 3D ramp block should compress & reconstruct with very small error at 512 bits (8 bpp)
  let src = FixedArray::make(BLOCK_SIZE, 0.0)
  let dst = FixedArray::make(BLOCK_SIZE, 0.0)
  for z = 0; z < 4; z = z + 1 {
    for y = 0; y < 4; y = y + 1 {
      for x = 0; x < 4; x = x + 1 {
        src[z * 16 + y * 4 + x] = 1.25 * x.to_double() - 0.75 * y.to_double() + 0.5 * z.to_double() + 4.0
      }
    }
  }
  let (enc, _used, _bits) = zfp_encode_block(src, 512)
  if !zfp_decode_block(enc, 512, dst) {
    return false
  }
  let mut max_err = 0.0
  for i = 0; i < BLOCK_SIZE; i = i + 1 {
    let e = (src[i] - dst[i]).abs()
    if e > max_err {
      max_err = e
    }
  }
  max_err < 1.0e-3
}

pub fn benchmark() -> UInt {
  if !verify_kat() {
    return 0xDEAD0001U
  }

  let fblock = FixedArray::make(BLOCK_SIZE, 0.0)
  let dblock = FixedArray::make(BLOCK_SIZE, 0.0)
  let bit_budgets = [256, 512, 1024] // 4, 8, 16 bits/value

  let mut hash = 2166136261U

  for regime = 0; regime < 2; regime = regime + 1 {
    for b_idx = 0; b_idx < 3; b_idx = b_idx + 1 {
      let budget = bit_budgets[b_idx]
      let mut total_bytes = 0
      let mut max_err = 0.0

      // Process 4x4x4 grid of blocks (16x16x16 = 4096 floats)
      for bz = 0; bz < 4; bz = bz + 1 {
        for by = 0; by < 4; by = by + 1 {
          for bx = 0; bx < 4; bx = bx + 1 {
            fill_3d_block(regime, bx, by, bz, fblock)
            let (enc, used_bytes, written_bits) = zfp_encode_block(fblock, budget)
            if !zfp_decode_block(enc, budget, dblock) {
              return 0xDEAD0010U + regime.reinterpret_as_uint()
            }
            total_bytes = total_bytes + used_bytes
            hash = fnv1a_u32(hash, written_bits.reinterpret_as_uint())

            for i = 0; i < BLOCK_SIZE; i = i + 1 {
              let err = (fblock[i] - dblock[i]).abs()
              if err > max_err {
                max_err = err
              }
              if (i & 15) == 0 {
                let q = (dblock[i] * 1024.0).to_int()
                hash = fnv1a_u32(hash, q.reinterpret_as_uint())
              }
            }
          }
        }
      }

      // Sanity check reconstruction quality for smooth regime
      if regime == 0 && budget >= 512 && max_err > 0.05 {
        return 0xDEAD0020U
      }
      hash = fnv1a_u32(hash, total_bytes.reinterpret_as_uint())
      hash = fnv1a_u32(hash, (max_err * 65536.0).to_int().reinterpret_as_uint())
    }
  }

  hash
}
