// ============================================================================
// SAM-Guided Exact Longest-Factor LZ77 Parser (Greedy + Lazy Parsing)
// ============================================================================

priv enum LzToken {
  Lit(Byte)
  Match(Int, Int) // (distance, length)
}

priv struct ParseStats {
  tokens : Array[LzToken]
  sam_states : Int
  sam_edges : Int
  sam_clones : Int
  matches : Int
  literals : Int
  max_match_len : Int
}

fn find_longest_sam_match(sam : SuffixAutomaton, data : Bytes, pos : Int) -> (Int, Int) {
  let n = data.length()
  let mut st = sam.root
  let mut mlen = 0
  let mut last_end = -1
  while pos + mlen < n {
    let c = data[pos + mlen].to_int()
    match st.get_edge(c) {
      None => break
      Some(nxt) => {
        st = nxt
        mlen = mlen + 1
        last_end = nxt.first_pos
      }
    }
  }
  if mlen == 0 || last_end < 0 {
    return (0, 0)
  }
  let match_start = last_end - mlen + 1
  let dist = pos - match_start
  (dist, mlen)
}

// Check immediate RLE/periodic overlap match ending right before pos
fn find_overlap_rle(data : Bytes, pos : Int) -> (Int, Int) {
  let n = data.length()
  let mut best_dist = 0
  let mut best_len = 0
  let max_p = if pos < 4 { pos } else { 4 }
  for p = 1; p <= max_p; p = p + 1 {
    let mut l = 0
    while pos + l < n && data[pos + l] == data[pos + l - p] {
      l = l + 1
    }
    if l > best_len {
      best_len = l
      best_dist = p
    }
  }
  (best_dist, best_len)
}

fn sam_lz77_parse(data : Bytes, lazy_mode : Bool) -> ParseStats {
  let n = data.length()
  let sam = SuffixAutomaton::new()
  let tokens : Array[LzToken] = []
  let mut pos = 0
  let mut matches = 0
  let mut literals = 0
  let mut max_match_len = 0

  while pos < n {
    let (d1, l1) = find_longest_sam_match(sam, data, pos)
    let (rd1, rl1) = find_overlap_rle(data, pos)
    let (best_d, best_l) = if rl1 > l1 { (rd1, rl1) } else { (d1, l1) }

    if best_l < 3 {
      tokens.push(Lit(data[pos]))
      literals = literals + 1
      sam.add_char(data[pos].to_int(), pos)
      pos = pos + 1
    } else if lazy_mode && pos + 1 < n {
      // Temporarily check match at pos + 1 after extending pos
      sam.add_char(data[pos].to_int(), pos)
      let (_, l2) = find_longest_sam_match(sam, data, pos + 1)
      let (_, rl2) = find_overlap_rle(data, pos + 1)
      let best_l2 = if rl2 > l2 { rl2 } else { l2 }

      if best_l2 > best_l + 1 {
        // Defer to longer match at pos + 1
        tokens.push(Lit(data[pos]))
        literals = literals + 1
        pos = pos + 1
      } else {
        tokens.push(Match(best_d, best_l))
        matches = matches + 1
        if best_l > max_match_len {
          max_match_len = best_l
        }
        for k = 1; k < best_l; k = k + 1 {
          sam.add_char(data[pos + k].to_int(), pos + k)
        }
        pos = pos + best_l
      }
    } else {
      tokens.push(Match(best_d, best_l))
      matches = matches + 1
      if best_l > max_match_len {
        max_match_len = best_l
      }
      for k = 0; k < best_l; k = k + 1 {
        sam.add_char(data[pos + k].to_int(), pos + k)
      }
      pos = pos + best_l
    }
  }

  {
    tokens,
    sam_states: sam.num_states,
    sam_edges: sam.num_edges,
    sam_clones: sam.num_clones,
    matches,
    literals,
    max_match_len,
  }
}
