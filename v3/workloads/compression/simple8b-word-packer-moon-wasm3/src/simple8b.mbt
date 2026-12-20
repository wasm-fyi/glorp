// Anh & Moffat Simple-8b 16-mode selector layout table:
// selector -> (item_count, bit_width_per_item)
let s8b_counts : FixedArray[Int] = [
  240, 120, 60, 30, 20, 15, 12, 10, 8, 7, 6, 5, 4, 3, 2, 1,
]

let s8b_bits : FixedArray[Int] = [
  0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 15, 20, 30, 60,
]

fn fits_bits(v : UInt64, bits : Int) -> Bool {
  if bits == 0 {
    v == 0UL
  } else if bits >= 64 {
    true
  } else {
    (v >> bits) == 0UL
  }
}

pub fn simple8b_encode(input : Array[UInt64]) -> Array[UInt64] {
  let n = input.length()
  let out : Array[UInt64] = []
  let mut pos = 0

  while pos < n {
    let rem = n - pos
    let mut chosen_sel = 15

    // Pick the greedy mode packing the most integers within remaining length
    for sel = 0; sel < 16; sel = sel + 1 {
      let cnt = s8b_counts[sel]
      if cnt > rem {
        continue
      }
      let bits = s8b_bits[sel]
      let mut ok = true
      for k = 0; k < cnt; k = k + 1 {
        if !fits_bits(input[pos + k], bits) {
          ok = false
          break
        }
      }
      if ok {
        chosen_sel = sel
        break
      }
    }

    let cnt = s8b_counts[chosen_sel]
    let bits = s8b_bits[chosen_sel]
    let mut word = chosen_sel.to_uint64() << 60
    if bits > 0 {
      let mask = (1UL << bits) - 1UL
      for k = 0; k < cnt; k = k + 1 {
        word = word | ((input[pos + k] & mask) << (k * bits))
      }
    }
    out.push(word)
    pos = pos + cnt
  }

  out
}

pub fn simple8b_decode(words : Array[UInt64], expected_len : Int) -> Array[UInt64] {
  let out : Array[UInt64] = Array::make(expected_len, 0UL)
  let mut pos = 0

  for w = 0; w < words.length(); w = w + 1 {
    let word = words[w]
    let sel = ((word >> 60) & 0xFUL).to_int()
    let cnt = s8b_counts[sel]
    let bits = s8b_bits[sel]
    if bits == 0 {
      for k = 0; k < cnt && pos < expected_len; k = k + 1 {
        out[pos] = 0UL
        pos = pos + 1
      }
    } else {
      let mask = (1UL << bits) - 1UL
      let mut payload = word
      for k = 0; k < cnt && pos < expected_len; k = k + 1 {
        out[pos] = payload & mask
        payload = payload >> bits
        pos = pos + 1
      }
    }
  }

  out
}
