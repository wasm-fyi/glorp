// 2D & 3D Morton (Z-order) and Hilbert space-filling curves + Tropf/Herzog BIGMIN

fn part1by1_64(v : UInt) -> UInt64 {
  let mut x = v.to_uint64() & 0xFFFFFFFFUL
  x = (x | (x << 16)) & 0x0000FFFF0000FFFFUL
  x = (x | (x << 8)) & 0x00FF00FF00FF00FFUL
  x = (x | (x << 4)) & 0x0F0F0F0F0F0F0F0FUL
  x = (x | (x << 2)) & 0x3333333333333333UL
  x = (x | (x << 1)) & 0x5555555555555555UL
  x
}

fn compact1by1_64(v : UInt64) -> UInt {
  let mut x = v & 0x5555555555555555UL
  x = (x | (x >> 1)) & 0x3333333333333333UL
  x = (x | (x >> 2)) & 0x0F0F0F0F0F0F0F0FUL
  x = (x | (x >> 4)) & 0x00FF00FF00FF00FFUL
  x = (x | (x >> 8)) & 0x0000FFFF0000FFFFUL
  x = (x | (x >> 16)) & 0x00000000FFFFFFFFUL
  x.to_uint()
}

pub fn morton2d_encode(x : UInt, y : UInt) -> UInt64 {
  part1by1_64(x) | (part1by1_64(y) << 1)
}

pub fn morton2d_decode(code : UInt64) -> (UInt, UInt) {
  (compact1by1_64(code), compact1by1_64(code >> 1))
}

fn part1by2_64(v : UInt) -> UInt64 {
  let mut x = v.to_uint64() & 0x1FFFFFUL // 21 bits
  x = (x | (x << 32)) & 0x1F00000000FFFFUL
  x = (x | (x << 16)) & 0x1F0000FF0000FFUL
  x = (x | (x << 8)) & 0x100F00F00F00F00FUL
  x = (x | (x << 4)) & 0x10C30C30C30C30C3UL
  x = (x | (x << 2)) & 0x1249249249249249UL
  x
}

fn compact1by2_64(v : UInt64) -> UInt {
  let mut x = v & 0x1249249249249249UL
  x = (x | (x >> 2)) & 0x10C30C30C30C30C3UL
  x = (x | (x >> 4)) & 0x100F00F00F00F00FUL
  x = (x | (x >> 8)) & 0x1F0000FF0000FFUL
  x = (x | (x >> 16)) & 0x1F00000000FFFFUL
  x = (x | (x >> 32)) & 0x1FFFFFUL
  x.to_uint()
}

pub fn morton3d_encode(x : UInt, y : UInt, z : UInt) -> UInt64 {
  part1by2_64(x) | (part1by2_64(y) << 1) | (part1by2_64(z) << 2)
}

pub fn morton3d_decode(code : UInt64) -> (UInt, UInt, UInt) {
  (compact1by2_64(code), compact1by2_64(code >> 1), compact1by2_64(code >> 2))
}

// 2D Hilbert curve encoding/decoding for order B (coords in [0, 2^B))
pub fn hilbert2d_encode(bits : Int, x0 : UInt, y0 : UInt) -> UInt64 {
  let mut x = x0
  let mut y = y0
  let mut d = 0UL
  let mut s = 1U << (bits - 1)
  while s > 0U {
    let rx = if (x & s) != 0U { 1U } else { 0U }
    let ry = if (y & s) != 0U { 1U } else { 0U }
    let quad = ((3U * rx) ^ ry).to_uint64()
    d += s.to_uint64() * s.to_uint64() * quad
    // Rotate/flip quadrant
    if ry == 0U {
      if rx == 1U {
        let n = (1U << bits) - 1U
        x = n - x
        y = n - y
      }
      let tmp = x
      x = y
      y = tmp
    }
    s = s >> 1
  }
  d
}

pub fn hilbert2d_decode(bits : Int, d0 : UInt64) -> (UInt, UInt) {
  let mut t = d0
  let mut x = 0U
  let mut y = 0U
  let mut s = 1U
  let limit = 1U << bits
  while s < limit {
    let rx = (1UL & (t >> 1)).to_uint()
    let ry = (1UL & (t ^ rx.to_uint64())).to_uint()
    if ry == 0U {
      if rx == 1U {
        x = s - 1U - x
        y = s - 1U - y
      }
      let tmp = x
      x = y
      y = tmp
    }
    x += s * rx
    y += s * ry
    t = t >> 2
    s = s << 1
  }
  (x, y)
}

// 3D Hilbert curve via Skilling's AxestoTranspose / TransposetoAxes
pub fn hilbert3d_encode(bits : Int, x0 : UInt, y0 : UInt, z0 : UInt) -> UInt64 {
  let x : FixedArray[UInt] = [x0, y0, z0]
  let m = 1U << (bits - 1)
  // Inverse undo (Gray -> binary transposed axes)
  let mut q = m
  while q > 1U {
    let p = q - 1U
    for i = 0; i < 3; i = i + 1 {
      if (x[i] & q) != 0U {
        x[0] = x[0] ^ p
      } else {
        let t = (x[0] ^ x[i]) & p
        x[0] = x[0] ^ t
        x[i] = x[i] ^ t
      }
    }
    q = q >> 1
  }
  // Gray encode
  for i = 1; i < 3; i = i + 1 {
    x[i] = x[i] ^ x[i - 1]
  }
  let mut t = 0U
  q = m
  while q > 1U {
    if (x[2] & q) != 0U {
      t = t ^ (q - 1U)
    }
    q = q >> 1
  }
  for i = 0; i < 3; i = i + 1 {
    x[i] = x[i] ^ t
  }
  // Interleave transposed axes into linear 3*bits Hilbert index
  let mut h = 0UL
  let mut bit = bits - 1
  while bit >= 0 {
    let mask = 1U << bit
    let b0 = if (x[0] & mask) != 0U { 1UL } else { 0UL }
    let b1 = if (x[1] & mask) != 0U { 1UL } else { 0UL }
    let b2 = if (x[2] & mask) != 0U { 1UL } else { 0UL }
    h = (h << 3) | (b0 << 2) | (b1 << 1) | b2
    bit -= 1
  }
  h
}

pub fn hilbert3d_decode(bits : Int, h : UInt64) -> (UInt, UInt, UInt) {
  let x : FixedArray[UInt] = [0U, 0U, 0U]
  for bit = 0; bit < bits; bit = bit + 1 {
    let shift = bit * 3
    let tri = (h >> shift) & 7UL
    if (tri & 4UL) != 0UL {
      x[0] = x[0] | (1U << bit)
    }
    if (tri & 2UL) != 0UL {
      x[1] = x[1] | (1U << bit)
    }
    if (tri & 1UL) != 0UL {
      x[2] = x[2] | (1U << bit)
    }
  }
  let n = 2U << (bits - 1)
  // Gray decode
  let mut t = x[2] >> 1
  let mut i = 2
  while i > 0 {
    x[i] = x[i] ^ x[i - 1]
    i -= 1
  }
  x[0] = x[0] ^ t
  // Undo excess work
  let mut q = 2U
  while q != n {
    let p = q - 1U
    let mut k = 2
    while k >= 0 {
      if (x[k] & q) != 0U {
        x[0] = x[0] ^ p
      } else {
        t = (x[0] ^ x[k]) & p
        x[0] = x[0] ^ t
        x[k] = x[k] ^ t
      }
      k -= 1
    }
    q = q << 1
  }
  (x[0], x[1], x[2])
}

// Tropf & Herzog BIGMIN for 2D Morton codes (bits <= 31)
// Returns the smallest Morton code >= z inside [zmin, zmax], or 0xFFFFFFFFFFFFFFFF if none > zmax.
pub fn morton_bigmin_nd(
  z : UInt64,
  zmin : UInt64,
  zmax : UInt64,
  dims : Int,
  total_bits : Int
) -> UInt64 {
  let mut bigmin = zmax
  let mut cur_min = zmin
  let mut cur_max = zmax
  // Load mask repeating bit every `dims` positions
  let mut load_mask = 0UL
  let mut b = 0
  while b < total_bits {
    load_mask = load_mask | (1UL << b)
    b += dims
  }

  let mut bit = total_bits - 1
  while bit >= 0 {
    let mask = 1UL << bit
    let z_bit = z & mask
    let min_bit = cur_min & mask
    let max_bit = cur_max & mask

    let axis_shift = bit % dims
    let axis_mask = load_mask << axis_shift

    if z_bit == 0UL {
      if min_bit == 0UL && max_bit != 0UL {
        // Exact Tropf rule: zero out lower bits of this dimension in cur_min after setting bit=1
        let lower_axis = axis_mask & (mask - 1UL)
        bigmin = (cur_min & lower_axis.lnot()) | mask
        // Clamp cur_max on this dimension: bit=0, lower bits of this dimension = 1
        cur_max = (cur_max & mask.lnot()) | lower_axis
      } else if min_bit != 0UL && max_bit != 0UL {
        // Entire box has bit=1 while z has bit=0 -> min is already the next valid BIGMIN
        return cur_min
      }
      // else (0, 0): both have 0, continue
    } else {
      if min_bit == 0UL && max_bit != 0UL {
        // Z=1, box spans 0..1 -> clamp cur_min on this dimension: bit=1, lower axis bits=0
        let lower_axis = axis_mask & (mask - 1UL)
        cur_min = (cur_min & lower_axis.lnot()) | mask
      } else if min_bit == 0UL && max_bit == 0UL {
        // Z=1 while entire box has bit=0 -> z exceeds box on this branch, return saved bigmin
        return bigmin
      }
    }
    bit -= 1
  }
  bigmin
}
