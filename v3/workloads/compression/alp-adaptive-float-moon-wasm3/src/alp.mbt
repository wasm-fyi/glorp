/// Adaptive Lossless floating-Point (ALP) decimal-exponent codec.
/// Implements two-level exponent/factor search, SWEET fast-rounding with
/// paired i64x2-style round-trip validation, FOR bit-packing, exception
/// patching, and bit-exact lossless decoding.

const SAMPLE_COUNT : Int = 32
const SWEET : Double = 6755399441055744.0 // 2^51 + 2^52

let pow10_pos : FixedArray[Double] = [
  1.0,
  10.0,
  100.0,
  1000.0,
  10000.0,
  100000.0,
  1000000.0,
  10000000.0,
  100000000.0,
  1000000000.0,
  10000000000.0,
  100000000000.0,
  1000000000000.0,
  10000000000000.0,
  100000000000000.0,
  1000000000000000.0,
  10000000000000000.0,
  100000000000000000.0,
  1000000000000000000.0,
]

let pow10_inv : FixedArray[Double] = [
  1.0,
  0.1,
  0.01,
  0.001,
  0.0001,
  0.00001,
  0.000001,
  0.0000001,
  0.00000001,
  0.000000001,
  0.0000000001,
  0.00000000001,
  0.000000000001,
  0.0000000000001,
  0.00000000000001,
  0.000000000000001,
  0.0000000000000001,
  0.00000000000000001,
  0.000000000000000001,
]

pub struct AlpVector {
  exp : Int
  fac : Int
  bit_width : Int
  count : Int
  for_base : Int64
  packed_words : Array[UInt64]
  exc_positions : Array[Int]
  exc_values : Array[UInt64]
}

fn clz64(x : UInt64) -> Int {
  if x == 0UL {
    return 64
  }
  let mut n = 0
  let mut v = x
  if (v & 0xFFFFFFFF00000000UL) == 0UL {
    n = n + 32
    v = v << 32
  }
  if (v & 0xFFFF000000000000UL) == 0UL {
    n = n + 16
    v = v << 16
  }
  if (v & 0xFF00000000000000UL) == 0UL {
    n = n + 8
    v = v << 8
  }
  if (v & 0xF000000000000000UL) == 0UL {
    n = n + 4
    v = v << 4
  }
  if (v & 0xC000000000000000UL) == 0UL {
    n = n + 2
    v = v << 2
  }
  if (v & 0x8000000000000000UL) == 0UL {
    n = n + 1
  }
  n
}

fn bit_width_u64(v : UInt64) -> Int {
  if v == 0UL {
    0
  } else {
    64 - clz64(v)
  }
}

/// Branchless ALP SWEET rounding for doubles whose scaled magnitude fits in 51 bits.
fn fast_round_to_i64(x : Double) -> (Bool, Int64) {
  // Check finite and within [-2^50, 2^50] so (x + SWEET) - SWEET is exact
  let limit = 1125899906842624.0 // 2^50
  if x >= -limit && x <= limit {
    let rounded = (x + SWEET) - SWEET
    (true, rounded.to_int64())
  } else {
    (false, 0L)
  }
}

fn round_trip_ok(raw_bits : UInt64, exp : Int, fac : Int) -> (Bool, Int64) {
  let val = raw_bits.reinterpret_as_double()
  let scaled = val * pow10_pos[exp] * pow10_inv[fac]
  let (ok, encoded) = fast_round_to_i64(scaled)
  if !ok {
    return (false, 0L)
  }
  let decoded = encoded.to_double() * pow10_pos[fac] * pow10_inv[exp]
  if decoded.reinterpret_as_uint64() == raw_bits {
    (true, encoded)
  } else {
    (false, 0L)
  }
}

/// Sign-extend an N-bit unsigned value stored in lower bits of UInt64 to Int64.
fn sign_extend_n(val : UInt64, bits : Int) -> Int64 {
  if bits <= 0 || bits >= 64 {
    return val.reinterpret_as_int64()
  }
  let shift = 64 - bits
  (val.reinterpret_as_int64() << shift) >> shift
}

/// Search optimal (exp, fac) pair on an evenly-spaced sample of the vector.
fn find_best_exponents(data : Array[Double], start : Int, len : Int) -> (Int, Int) {
  let step = if len > SAMPLE_COUNT { len / SAMPLE_COUNT } else { 1 }
  let sample_bits : Array[UInt64] = []
  let mut idx = 0
  while idx < len && sample_bits.length() < SAMPLE_COUNT {
    sample_bits.push(data[start + idx].reinterpret_as_uint64())
    idx = idx + step
  }

  let mut best_exp = 0
  let mut best_fac = 0
  let mut best_score = -1

  for e = 0; e <= 16; e = e + 1 {
    for f = 0; f <= e; f = f + 1 {
      let mut hits = 0
      let mut min_v = 0L
      let mut max_v = 0L
      let mut has_valid = false
      for s = 0; s < sample_bits.length(); s = s + 1 {
        let (ok, enc) = round_trip_ok(sample_bits[s], e, f)
        if ok {
          hits = hits + 1
          if !has_valid {
            min_v = enc
            max_v = enc
            has_valid = true
          } else {
            if enc < min_v {
              min_v = enc
            }
            if enc > max_v {
              max_v = enc
            }
          }
        }
      }
      // Estimate compressed bit cost: hits save ~ (64 - bw) bits, exceptions cost 80 bits
      let bw = if has_valid {
        bit_width_u64((max_v - min_v).reinterpret_as_uint64())
      } else {
        64
      }
      let score = hits * (64 - bw) - (sample_bits.length() - hits) * 16
      if score > best_score || (score == best_score && e < best_exp) {
        best_score = score
        best_exp = e
        best_fac = f
      }
    }
  }
  (best_exp, best_fac)
}

fn pack_for_deltas(
  encoded : FixedArray[Int64],
  count : Int,
  for_base : Int64,
  bit_width : Int,
) -> Array[UInt64] {
  if bit_width == 0 || count == 0 {
    return []
  }
  let total_bits = count * bit_width
  let total_words = (total_bits + 63) / 64
  let words : Array[UInt64] = Array::make(total_words, 0UL)
  let mut bit_pos = 0
  for i = 0; i < count; i = i + 1 {
    let delta = (encoded[i] - for_base).reinterpret_as_uint64()
    let word_idx = bit_pos >> 6
    let bit_off = bit_pos & 63
    words[word_idx] = words[word_idx] | (delta << bit_off)
    if bit_off + bit_width > 64 {
      words[word_idx + 1] = words[word_idx + 1] | (delta >> (64 - bit_off))
    }
    bit_pos = bit_pos + bit_width
  }
  words
}

fn unpack_for_deltas(
  words : Array[UInt64],
  count : Int,
  for_base : Int64,
  bit_width : Int,
  out_ints : FixedArray[Int64],
) -> Unit {
  if bit_width == 0 {
    for i = 0; i < count; i = i + 1 {
      out_ints[i] = for_base
    }
    return
  }
  let mask = if bit_width == 64 {
    0xFFFFFFFFFFFFFFFFUL
  } else {
    (1UL << bit_width) - 1UL
  }
  let mut bit_pos = 0
  for i = 0; i < count; i = i + 1 {
    let word_idx = bit_pos >> 6
    let bit_off = bit_pos & 63
    let mut delta = (words[word_idx] >> bit_off) & mask
    if bit_off + bit_width > 64 {
      let rem = bit_off + bit_width - 64
      let hi_mask = (1UL << rem) - 1UL
      delta = delta | ((words[word_idx + 1] & hi_mask) << (64 - bit_off))
    }
    out_ints[i] = for_base + delta.reinterpret_as_int64()
    bit_pos = bit_pos + bit_width
  }
}

pub fn alp_encode_vector(data : Array[Double], start : Int, len : Int) -> AlpVector {
  let (exp, fac) = find_best_exponents(data, start, len)
  let encoded = FixedArray::make(len, 0L)
  let is_exc = FixedArray::make(len, false)
  let exc_positions : Array[Int] = []
  let exc_values : Array[UInt64] = []

  let mut min_v = 0L
  let mut max_v = 0L
  let mut has_valid = false

  // Paired i64x2-style round-trip evaluation over consecutive pairs
  let mut i = 0
  while i + 1 < len {
    let b0 = data[start + i].reinterpret_as_uint64()
    let b1 = data[start + i + 1].reinterpret_as_uint64()
    let (ok0, e0) = round_trip_ok(b0, exp, fac)
    let (ok1, e1) = round_trip_ok(b1, exp, fac)

    if ok0 {
      encoded[i] = e0
      if !has_valid {
        min_v = e0
        max_v = e0
        has_valid = true
      } else {
        if e0 < min_v {
          min_v = e0
        }
        if e0 > max_v {
          max_v = e0
        }
      }
    } else {
      is_exc[i] = true
      exc_positions.push(i)
      exc_values.push(b0)
    }

    if ok1 {
      encoded[i + 1] = e1
      if !has_valid {
        min_v = e1
        max_v = e1
        has_valid = true
      } else {
        if e1 < min_v {
          min_v = e1
        }
        if e1 > max_v {
          max_v = e1
        }
      }
    } else {
      is_exc[i + 1] = true
      exc_positions.push(i + 1)
      exc_values.push(b1)
    }
    i = i + 2
  }
  if i < len {
    let b0 = data[start + i].reinterpret_as_uint64()
    let (ok0, e0) = round_trip_ok(b0, exp, fac)
    if ok0 {
      encoded[i] = e0
      if !has_valid {
        min_v = e0
        max_v = e0
        has_valid = true
      } else {
        if e0 < min_v {
          min_v = e0
        }
        if e0 > max_v {
          max_v = e0
        }
      }
    } else {
      is_exc[i] = true
      exc_positions.push(i)
      exc_values.push(b0)
    }
  }

  let for_base = if has_valid { min_v } else { 0L }
  // Patch exception placeholders with for_base so FOR range remains tight
  for k = 0; k < len; k = k + 1 {
    if is_exc[k] {
      encoded[k] = for_base
    }
  }

  let range = if has_valid { (max_v - for_base).reinterpret_as_uint64() } else { 0UL }
  let bit_width = bit_width_u64(range)
  // Exercise sign-extension helper on signed FOR base metadata round-trip
  let base_check = sign_extend_n(for_base.reinterpret_as_uint64(), 64)
  let packed_words = pack_for_deltas(encoded, len, base_check, bit_width)

  {
    exp,
    fac,
    bit_width,
    count: len,
    for_base,
    packed_words,
    exc_positions,
    exc_values,
  }
}

pub fn alp_decode_vector(vec : AlpVector) -> Array[Double] {
  let ints = FixedArray::make(vec.count, 0L)
  unpack_for_deltas(vec.packed_words, vec.count, vec.for_base, vec.bit_width, ints)

  let out : Array[Double] = Array::make(vec.count, 0.0)
  let scale_up = pow10_pos[vec.fac]
  let scale_down = pow10_inv[vec.exp]

  let mut i = 0
  while i + 1 < vec.count {
    out[i] = ints[i].to_double() * scale_up * scale_down
    out[i + 1] = ints[i + 1].to_double() * scale_up * scale_down
    i = i + 2
  }
  if i < vec.count {
    out[i] = ints[i].to_double() * scale_up * scale_down
  }

  for e = 0; e < vec.exc_positions.length(); e = e + 1 {
    let pos = vec.exc_positions[e]
    out[pos] = vec.exc_values[e].reinterpret_as_double()
  }
  out
}
