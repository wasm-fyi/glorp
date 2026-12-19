fn part1by2_u64(n : UInt64) -> UInt64 {
  let mut x = n & 0x1FFFFFUL // 21 bits per axis -> 63-bit Morton code
  x = (x | (x << 32)) & 0x1F00000000FFFFUL
  x = (x | (x << 16)) & 0x1F0000FF0000FFUL
  x = (x | (x << 8)) & 0x100F00F00F00F00FUL
  x = (x | (x << 4)) & 0x10C30C30C30C30C3UL
  x = (x | (x << 2)) & 0x1249249249249249UL
  x
}

fn morton3d(ix : Int, iy : Int, iz : Int) -> UInt64 {
  let ox = (ix + 1048576).to_uint64()
  let oy = (iy + 1048576).to_uint64()
  let oz = (iz + 1048576).to_uint64()
  part1by2_u64(ox) | (part1by2_u64(oy) << 1) | (part1by2_u64(oz) << 2)
}

fn hash_morton_slot(key : UInt64, mask : Int) -> Int {
  let mut h = key * 0x9E3779B97F4A7C15UL
  h = h ^ (h >> 30)
  h = h * 0xBF58476D1CE4E5B9UL
  h = h ^ (h >> 27)
  h.to_int() & mask
}

fn floor_cell(x : Double, inv_h : Double) -> Int {
  let scaled = x * inv_h
  let i = scaled.to_int()
  if scaled < i.to_double() {
    i - 1
  } else {
    i
  }
}
