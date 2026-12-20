// RFC 7932 Section 7.1: Literal & Distance Context Modeling
// Exact 2048-byte context lookup tables for LSB6, MSB6, UTF8, and SIGNED modes.

const CONTEXT_LSB6 : Int = 0
const CONTEXT_MSB6 : Int = 1
const CONTEXT_UTF8 : Int = 2

let utf8_lut_p1 : FixedArray[Int] = [
   0,  0,  0,  0,  0,  0,  0,  0,  0,  4,  4,  0,  0,  4,  0,  0,
   0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,
   8, 12, 16, 12, 12, 20, 12, 16, 24, 28, 12, 12, 32, 12, 36, 12,
  44, 44, 44, 44, 44, 44, 44, 44, 44, 44, 32, 32, 24, 40, 28, 12,
  12, 48, 52, 52, 52, 48, 52, 52, 52, 48, 52, 52, 52, 52, 52, 48,
  52, 52, 52, 52, 52, 48, 52, 52, 52, 52, 52, 24, 12, 28, 12, 12,
  12, 56, 60, 60, 60, 56, 60, 60, 60, 56, 60, 60, 60, 60, 60, 56,
  60, 60, 60, 60, 60, 56, 60, 60, 60, 60, 60, 24, 12, 28, 12,  0,
   0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,
   0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,
   0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,
   0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,  0,  1,
   2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,
   2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,
   2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,
   2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,  2,  3,
]

let utf8_lut_p2 : FixedArray[Int] = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1,
  1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1,
  1, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
  3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 1, 1, 1, 1, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
]

fn signed_lut_entry(b : Int) -> Int {
  // Exact RFC 7932 Signed context lookup using sign-extended byte semantics
  let sb = (b << 24) >> 24
  if sb == 0 {
    0
  } else if sb > 0 && sb <= 15 {
    1
  } else if sb >= 16 && sb <= 63 {
    2
  } else if sb >= 64 {
    3
  } else if sb >= -128 && sb <= -65 {
    4
  } else if sb >= -64 && sb <= -17 {
    5
  } else if sb >= -16 && sb <= -2 {
    6
  } else {
    7
  }
}

/// Computes RFC 7932 literal context ID in 0..63 given context mode and previous 2 bytes (p1=last, p2=second-last).
fn literal_context_id(mode : Int, p1 : Int, p2 : Int) -> Int {
  if mode == CONTEXT_LSB6 {
    p1 & 63
  } else if mode == CONTEXT_MSB6 {
    (p1 >> 2) & 63
  } else if mode == CONTEXT_UTF8 {
    utf8_lut_p1[p1 & 255] | utf8_lut_p2[p2 & 255]
  } else {
    (signed_lut_entry(p1 & 255) << 3) | signed_lut_entry(p2 & 255)
  }
}

/// RFC 7932 distance context ID (0..3) from copy length.
fn distance_context_id(copy_len : Int) -> Int {
  if copy_len <= 2 {
    0
  } else if copy_len == 3 {
    1
  } else if copy_len == 4 {
    2
  } else {
    3
  }
}

/// 3-context literal tree cluster map for UTF8 mode (64 contexts -> 3 prefix-code trees):
///   Tree 0: whitespace, punctuation, delimiters, control bytes (contexts 0..43)
///   Tree 1: digits & uppercase ASCII / UTF-8 lead contexts (contexts 44..55)
///   Tree 2: lowercase letters & word-interior contexts (contexts 56..63)
fn build_three_context_lit_map() -> FixedArray[Int] {
  let cmap = FixedArray::make(64, 0)
  for c = 0; c < 64; c = c + 1 {
    if c >= 56 {
      cmap[c] = 2
    } else if c >= 44 {
      cmap[c] = 1
    } else {
      cmap[c] = 0
    }
  }
  cmap
}
