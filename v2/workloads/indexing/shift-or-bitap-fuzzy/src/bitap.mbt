pub struct BitapMatch {
  end_pos : Int
  min_errors : Int
}

pub struct BitapMatcher {
  masks : FixedArray[UInt64]
  pat_len : Int
  accept_bit : UInt64
}

pub fn BitapMatcher::new(pattern : FixedArray[Int], pat_len : Int) -> BitapMatcher {
  let masks = FixedArray::make(256, 0xFFFFFFFFFFFFFFFFUL)
  for j = 0; j < pat_len; j = j + 1 {
    let ch = pattern[j] & 0xFF
    masks[ch] = masks[ch] & (0xFFFFFFFFFFFFFFFFUL ^ (1UL << j))
  }
  let accept_bit = 1UL << (pat_len - 1)
  { masks, pat_len, accept_bit }
}

/// Baeza-Yates Shift-Or k-mismatch (Hamming distance <= k) single-pass matcher.
pub fn BitapMatcher::search_hamming(
  self : BitapMatcher,
  text : FixedArray[Int],
  text_len : Int,
  k : Int,
) -> Array[BitapMatch] {
  let matches : Array[BitapMatch] = []
  let r = FixedArray::make(k + 1, 0xFFFFFFFFFFFFFFFFUL)

  for i = 0; i < text_len; i = i + 1 {
    let ch_mask = self.masks[text[i] & 0xFF]
    let mut prev_old = r[0]
    r[0] = (prev_old << 1) | ch_mask

    for d = 1; d <= k; d = d + 1 {
      let cur_old = r[d]
      let shifted_match = (cur_old << 1) | ch_mask
      let subst = prev_old << 1
      r[d] = shifted_match & subst
      prev_old = cur_old
    }

    let mut best_err = -1
    for d = 0; d <= k; d = d + 1 {
      if (r[d] & self.accept_bit) == 0UL {
        best_err = d
        break
      }
    }
    if best_err >= 0 {
      matches.push({ end_pos: i, min_errors: best_err })
    }
  }
  matches
}

/// Wu-Manber / Bitap k-edit (Levenshtein distance <= k) single-pass matcher.
pub fn BitapMatcher::search_levenshtein(
  self : BitapMatcher,
  text : FixedArray[Int],
  text_len : Int,
  k : Int,
) -> Array[BitapMatch] {
  let matches : Array[BitapMatch] = []
  let r = FixedArray::make(k + 1, 0xFFFFFFFFFFFFFFFFUL)
  for d = 0; d <= k; d = d + 1 {
    r[d] = 0xFFFFFFFFFFFFFFFFUL << d
  }

  for i = 0; i < text_len; i = i + 1 {
    let ch_mask = self.masks[text[i] & 0xFF]
    let mut prev_old = r[0]
    r[0] = (prev_old << 1) | ch_mask

    for d = 1; d <= k; d = d + 1 {
      let cur_old = r[d]
      let exact = (cur_old << 1) | ch_mask
      let subst = prev_old << 1
      let insert_text = prev_old
      let delete_pat = r[d - 1] << 1
      r[d] = exact & subst & insert_text & delete_pat
      prev_old = cur_old
    }

    let mut best_err = -1
    for d = 0; d <= k; d = d + 1 {
      if (r[d] & self.accept_bit) == 0UL {
        best_err = d
        break
      }
    }
    if best_err >= 0 {
      matches.push({ end_pos: i, min_errors: best_err })
    }
  }
  matches
}
