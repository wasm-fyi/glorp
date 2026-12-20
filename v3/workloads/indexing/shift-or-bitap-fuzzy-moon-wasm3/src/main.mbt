fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn xorshift64(state : UInt64) -> UInt64 {
  let mut x = state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

/// Reference exact Hamming distance check ending at text[end_pos].
fn ref_hamming_min_err(
  text : FixedArray[Int],
  pat : FixedArray[Int],
  pat_len : Int,
  end_pos : Int,
  max_k : Int,
) -> Int {
  if end_pos + 1 < pat_len {
    return -1
  }
  let start = end_pos + 1 - pat_len
  let mut err = 0
  for j = 0; j < pat_len; j = j + 1 {
    if text[start + j] != pat[j] {
      err = err + 1
    }
  }
  if err <= max_k { err } else { -1 }
}

/// Reference DP verification for Levenshtein semi-global end position <= max_k.
fn ref_levenshtein_matches(
  text : FixedArray[Int],
  text_len : Int,
  pat : FixedArray[Int],
  pat_len : Int,
  max_k : Int,
) -> Array[BitapMatch] {
  let out : Array[BitapMatch] = []
  let mut prev = FixedArray::make(pat_len + 1, 0)
  let mut cur = FixedArray::make(pat_len + 1, 0)
  for j = 0; j <= pat_len; j = j + 1 {
    prev[j] = j
  }
  for i = 0; i < text_len; i = i + 1 {
    cur[0] = 0
    for j = 1; j <= pat_len; j = j + 1 {
      let cost = if text[i] == pat[j - 1] { 0 } else { 1 }
      let a = prev[j] + 1
      let b = cur[j - 1] + 1
      let c = prev[j - 1] + cost
      let mut m = if a < b { a } else { b }
      if c < m {
        m = c
      }
      cur[j] = m
    }
    if cur[pat_len] <= max_k {
      out.push({ end_pos: i, min_errors: cur[pat_len] })
    }
    let tmp = prev
    prev = cur
    cur = tmp
  }
  out
}

fn make_dna_corpus(len : Int, seed : UInt64) -> FixedArray[Int] {
  let bases : FixedArray[Int] = [65, 67, 71, 84] // 'A', 'C', 'G', 'T'
  let buf = FixedArray::make(len, 65)
  let mut rng = seed
  for i = 0; i < len; i = i + 1 {
    rng = xorshift64(rng)
    buf[i] = bases[(rng % 4UL).to_int()]
  }
  buf
}

fn make_ascii_corpus(len : Int, seed : UInt64) -> FixedArray[Int] {
  let buf = FixedArray::make(len, 97)
  let mut rng = seed
  for i = 0; i < len; i = i + 1 {
    rng = xorshift64(rng)
    buf[i] = 97 + (rng % 26UL).to_int()
  }
  buf
}

pub fn benchmark() -> UInt64 {
  let mut digest = 14695981039346656037UL
  let mut rng = 0x9E3779B97F4A7C15UL

  // 1. DNA sequence k-mismatch & k-edit approximate matching
  let dna_len = 2048
  let dna = make_dna_corpus(dna_len, 0x243F6A8885A308D3UL)

  // Pattern of length 18 ("ACGTACGTACGTTAGCTA")
  let pat_dna : FixedArray[Int] = [
    65, 67, 71, 84, 65, 67, 71, 84, 65, 67, 71, 84, 84, 65, 71, 67, 84, 65,
  ]
  let pat_dna_len = 18

  // Inject noisy occurrences (substitutions, insertions, deletions)
  for pos = 64; pos < dna_len - 40; pos = pos + 180 {
    rng = xorshift64(rng)
    let mode = (rng % 3UL).to_int()
    if mode == 0 {
      // Exact or 2-mismatch copy
      for j = 0; j < pat_dna_len; j = j + 1 {
        dna[pos + j] = pat_dna[j]
      }
      dna[pos + 5] = 78 // 'N' mismatch 1
      dna[pos + 13] = 78 // 'N' mismatch 2
    } else if mode == 1 {
      // 1-deletion copy (17 chars)
      let mut w = 0
      for j = 0; j < pat_dna_len; j = j + 1 {
        if j != 7 {
          dna[pos + w] = pat_dna[j]
          w = w + 1
        }
      }
    } else {
      // 1-insertion copy (19 chars)
      let mut w = 0
      for j = 0; j < pat_dna_len; j = j + 1 {
        if j == 9 {
          dna[pos + w] = 78
          w = w + 1
        }
        dna[pos + w] = pat_dna[j]
        w = w + 1
      }
    }
  }

  let dna_matcher = BitapMatcher::new(pat_dna, pat_dna_len)
  let h_hits = dna_matcher.search_hamming(dna, dna_len, 2)
  let l_hits = dna_matcher.search_levenshtein(dna, dna_len, 2)
  let ref_l = ref_levenshtein_matches(dna, dna_len, pat_dna, pat_dna_len, 2)

  // Verify Hamming matches bit-for-bit against reference
  let mut ref_h_cnt = 0
  for i = 0; i < dna_len; i = i + 1 {
    if ref_hamming_min_err(dna, pat_dna, pat_dna_len, i, 2) >= 0 {
      ref_h_cnt = ref_h_cnt + 1
    }
  }
  if h_hits.length() != ref_h_cnt {
    return 0xDEAD0001UL
  }
  for idx = 0; idx < h_hits.length(); idx = idx + 1 {
    let m = h_hits[idx]
    let exp = ref_hamming_min_err(dna, pat_dna, pat_dna_len, m.end_pos, 2)
    if exp != m.min_errors {
      return 0xDEAD0002UL
    }
    digest = fnv1a_u64(digest, m.end_pos.to_uint64())
    digest = fnv1a_u64(digest, m.min_errors.to_uint64())
  }

  // Verify Levenshtein matches bit-for-bit against DP reference
  if l_hits.length() != ref_l.length() {
    return 0xDEAD0003UL
  }
  for idx = 0; idx < l_hits.length(); idx = idx + 1 {
    if l_hits[idx].end_pos != ref_l[idx].end_pos || l_hits[idx].min_errors != ref_l[idx].min_errors {
      return 0xDEAD0004UL
    }
    digest = fnv1a_u64(digest, l_hits[idx].end_pos.to_uint64())
    digest = fnv1a_u64(digest, l_hits[idx].min_errors.to_uint64())
  }

  // 2. Long pattern (m = 48) ASCII k=3 fuzzy matching across 4096-byte log stream
  let txt_len = 4096
  let txt = make_ascii_corpus(txt_len, 0x517CC1B727220A95UL)
  let pat_long = FixedArray::make(48, 97)
  for j = 0; j < 48; j = j + 1 {
    pat_long[j] = 97 + ((j * 7 + 3) % 26)
  }

  for pos = 120; pos < txt_len - 80; pos = pos + 310 {
    for j = 0; j < 48; j = j + 1 {
      txt[pos + j] = pat_long[j]
    }
    txt[pos + 4] = 122
    txt[pos + 21] = 122
    txt[pos + 39] = 122
  }

  let long_matcher = BitapMatcher::new(pat_long, 48)
  let long_h = long_matcher.search_hamming(txt, txt_len, 3)
  let long_l = long_matcher.search_levenshtein(txt, txt_len, 3)
  let ref_long_l = ref_levenshtein_matches(txt, txt_len, pat_long, 48, 3)

  if long_l.length() != ref_long_l.length() {
    return 0xDEAD0005UL
  }
  for idx = 0; idx < long_h.length(); idx = idx + 1 {
    digest = fnv1a_u64(digest, long_h[idx].end_pos.to_uint64())
    digest = fnv1a_u64(digest, long_h[idx].min_errors.to_uint64())
  }
  for idx = 0; idx < long_l.length(); idx = idx + 1 {
    if long_l[idx].end_pos != ref_long_l[idx].end_pos || long_l[idx].min_errors != ref_long_l[idx].min_errors {
      return 0xDEAD0006UL
    }
    digest = fnv1a_u64(digest, long_l[idx].end_pos.to_uint64())
  }

  digest
}
