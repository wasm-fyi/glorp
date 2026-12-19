// Official Khronos ETC1 modifier tables and pixel index orderings.
// Reference: Khronos OES_compressed_ETC1_RGB8_texture specification.

let etc1_modifiers : FixedArray[FixedArray[Int]] = [
  [2, 8, -2, -8],
  [5, 17, -5, -17],
  [9, 29, -9, -29],
  [13, 42, -13, -42],
  [18, 60, -18, -60],
  [24, 80, -24, -80],
  [33, 106, -33, -106],
  [47, 183, -47, -183],
]

// Maps 2-bit selector (msb << 1 | lsb) to modifier table index 0..3:
// (msb=0, lsb=0) -> +small (0)
// (msb=0, lsb=1) -> +large (1)
// (msb=1, lsb=0) -> -small (2)
// (msb=1, lsb=1) -> -large (3)
let selector_to_mod_idx : FixedArray[Int] = [0, 1, 2, 3]

fn clamp_u8(v : Int) -> Int {
  if v < 0 {
    0
  } else if v > 255 {
    255
  } else {
    v
  }
}

fn clamp_range(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

fn extend_4to8(c : Int) -> Int {
  (c << 4) | c
}

fn extend_5to8(c : Int) -> Int {
  (c << 3) | (c >> 2)
}

fn quantize_8to4(c : Int) -> Int {
  clamp_range((c * 15 + 127) / 255, 0, 15)
}

fn quantize_8to5(c : Int) -> Int {
  clamp_range((c * 31 + 127) / 255, 0, 31)
}

// Subblock pixel indices in column-major ETC1 order (p = x * 4 + y):
// flip = 0 (vertical split): subblock 0 = cols 0..1 (indices 0..7), subblock 1 = cols 2..3 (indices 8..15)
// flip = 1 (horizontal split): subblock 0 = rows 0..1, subblock 1 = rows 2..3
let subblock_flip0_s0 : FixedArray[Int] = [0, 1, 2, 3, 4, 5, 6, 7]
let subblock_flip0_s1 : FixedArray[Int] = [8, 9, 10, 11, 12, 13, 14, 15]
let subblock_flip1_s0 : FixedArray[Int] = [0, 1, 4, 5, 8, 9, 12, 13]
let subblock_flip1_s1 : FixedArray[Int] = [2, 3, 6, 7, 10, 11, 14, 15]
