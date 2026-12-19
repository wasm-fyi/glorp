// Exported Benchmark Entrypoint: Ukkonen O(n) Suffix Tree on WasmGC

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn naive_locate(text : Array[Int], pat : Array[Int]) -> Array[Int] {
  let out : Array[Int] = Array()
  let n = text.length()
  let m = pat.length()
  if m == 0 || m > n {
    return out
  }
  for i = 0; i <= n - m; i = i + 1 {
    let mut ok = true
    for j = 0; j < m; j = j + 1 {
      if text[i + j] != pat[j] {
        ok = false
        break
      }
    }
    if ok {
      out.push(i)
    }
  }
  out
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Single-string Ukkonen Suffix Tree over 1600 bp DNA corpus
  let text = build_dna_corpus(1600, 0xA1B2_C3D4_E5F6_0123UL)
  let st = SuffixTree::build(text, [text.length() - 1])

  // Verify distinct substrings & LRS
  let distinct = st.distinct_substrings()
  let (lrs_start, lrs_len) = st.longest_repeated_substring()
  h = fnv_u64(h, distinct.reinterpret_as_uint64())
  h = fnv_u64(h, lrs_start.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, lrs_len.to_int64().reinterpret_as_uint64())

  // Check LRS really repeats at least twice
  if lrs_len > 0 {
    let lrs_pat : Array[Int] = Array(capacity=lrs_len)
    for j = 0; j < lrs_len; j = j + 1 {
      lrs_pat.push(text[lrs_start + j])
    }
    let lrs_cnt = try {
      st.count_occurrences(lrs_pat)
    } catch {
      _ => -1
    }
    if lrs_cnt < 2 {
      return 0xDEAD0001UL
    }
    h = fnv_u64(h, lrs_cnt.to_int64().reinterpret_as_uint64())
  }

  // 2. Pattern locate & count verification against naive oracle (36 patterns)
  let rng : Ref[UInt64] = { val: 0x55AA_33CC_7788_1122UL }
  for p = 0; p < 36; p = p + 1 {
    let pat : Array[Int] = Array()
    let plen = 4 + (p % 7)
    if p < 28 {
      let off = (splitmix64(rng) % (text.length() - plen - 1).to_uint64()).to_int()
      for j = 0; j < plen; j = j + 1 {
        pat.push(text[off + j])
      }
    } else {
      // Negative/rare patterns
      for j = 0; j < plen; j = j + 1 {
        pat.push(65 + ((p + j) % 4))
      }
    }
    let cnt = try {
      st.count_occurrences(pat)
    } catch {
      _ => -1
    }
    let locs = try {
      st.locate_all(pat)
    } catch {
      _ => []
    }
    let expected = naive_locate(text, pat)
    if cnt != expected.length() || locs.length() != expected.length() {
      return 0xDEAD0002UL ^ p.to_int64().reinterpret_as_uint64()
    }
    for k = 0; k < locs.length(); k = k + 1 {
      if locs[k] != expected[k] {
        return 0xDEAD0003UL
      }
      h = fnv_u64(h, locs[k].to_int64().reinterpret_as_uint64())
    }
  }

  // 3. Exercise typed error handling (empty pattern + invalid k) & k-th lex suffix
  let empty_err = try {
    let _ = st.count_occurrences([])
    0UL
  } catch {
    EmptyPattern => 0x1111UL
    _ => 0x2222UL
  }
  h = fnv_u64(h, empty_err)

  let mut prev_sidx = -1
  for step = 0; step < 32; step = step + 1 {
    let k = (step * (text.length() / 32)) % text.length()
    let sidx = try {
      st.kth_lex_suffix(k)
    } catch {
      _ => -1
    }
    if sidx < 0 || sidx == prev_sidx {
      return 0xDEAD0004UL
    }
    if prev_sidx >= 0 && text[prev_sidx] > text[sidx] {
      return 0xDEAD0005UL
    }
    prev_sidx = sidx
    h = fnv_u64(h, sidx.to_int64().reinterpret_as_uint64())
  }

  let oob_err = try {
    let _ = st.kth_lex_suffix(text.length() + 5)
    0UL
  } catch {
    InvalidRank(v) => v.to_int64().reinterpret_as_uint64()
    _ => 0UL
  }
  h = fnv_u64(h, oob_err)

  // 4. Generalized Suffix Tree over 4 documents -> Longest Common Substring
  let (gtext, doc_ends) = build_multi_doc_corpus(4, 360, 0x7777_8888_9999_AAAAUL)
  let gst = SuffixTree::build(gtext, doc_ends)
  let (lcs_start, lcs_len) = gst.longest_common_substring(0b1111)
  if lcs_len < 14 {
    return 0xDEAD0006UL
  }
  h = fnv_u64(h, lcs_start.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, lcs_len.to_int64().reinterpret_as_uint64())
  for j = 0; j < lcs_len; j = j + 1 {
    h = fnv_u64(h, gtext[lcs_start + j].to_int64().reinterpret_as_uint64())
  }

  // Pairwise LCS check (docs 0 and 2)
  let (p_start, p_len) = gst.longest_common_substring(0b0101)
  h = fnv_u64(h, p_start.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, p_len.to_int64().reinterpret_as_uint64())

  h
}
