// LZ4-HC Greedy Parser and Dynamic-Programming Optimal Parser.

let max_block_size : Int = 24576
let inf_cost : Int = 0x3FFFFFFF

priv struct OptimalWorkspace {
  hc : HashChain
  price : FixedArray[Int]
  litlen : FixedArray[Int]
  mlen : FixedArray[Int]
  off : FixedArray[Int]
  cand_len : FixedArray[Int]
  cand_off : FixedArray[Int]
  seq_lits : FixedArray[Int]
  seq_offs : FixedArray[Int]
  seq_mlens : FixedArray[Int]
}

fn OptimalWorkspace::new() -> OptimalWorkspace {
  let n = max_block_size + 1
  {
    hc: HashChain::new(),
    price: FixedArray::make(n, inf_cost),
    litlen: FixedArray::make(n, 0),
    mlen: FixedArray::make(n, 0),
    off: FixedArray::make(n, 0),
    cand_len: FixedArray::make(512, 0),
    cand_off: FixedArray::make(512, 0),
    seq_lits: FixedArray::make(n, 0),
    seq_offs: FixedArray::make(n, 0),
    seq_mlens: FixedArray::make(n, 0),
  }
}

fn lz4hc_compress_greedy(
  ws : OptimalWorkspace,
  src : FixedArray[Byte],
  src_len : Int,
  out : FixedArray[Byte],
  max_attempts : Int
) -> Int {
  ws.hc.reset()
  let ip_limit = src_len - mf_limit
  let match_limit = src_len - last_literals
  let mut ip = 0
  let mut anchor = 0
  let mut op = 0

  while ip <= ip_limit {
    let n = ws.hc.find_matches(
      src,
      ip,
      match_limit,
      max_attempts,
      ws.cand_len,
      ws.cand_off,
    )
    if n == 0 {
      ip = ip + 1
      continue
    }
    let best_len = ws.cand_len[n - 1]
    let best_off = ws.cand_off[n - 1]
    // Non-lazy / simple 1-step lazy check
    if ip + 1 <= ip_limit {
      let n2 = ws.hc.find_matches(
        src,
        ip + 1,
        match_limit,
        max_attempts,
        ws.cand_len,
        ws.cand_off,
      )
      if n2 > 0 && ws.cand_len[n2 - 1] > best_len + 1 {
        ip = ip + 1
        continue
      }
    }
    op = emit_lz4_sequence(src, anchor, ip - anchor, best_off, best_len, out, op)
    ip = ip + best_len
    anchor = ip
  }
  emit_lz4_last_literals(src, anchor, src_len - anchor, out, op)
}

fn lz4hc_compress_optimal(
  ws : OptimalWorkspace,
  src : FixedArray[Byte],
  src_len : Int,
  out : FixedArray[Byte],
  max_attempts : Int
) -> Int {
  if src_len <= mf_limit {
    return emit_lz4_last_literals(src, 0, src_len, out, 0)
  }

  ws.hc.reset()
  for i = 0; i <= src_len; i = i + 1 {
    ws.price[i] = inf_cost
    ws.litlen[i] = 0
    ws.mlen[i] = 0
    ws.off[i] = 0
  }
  ws.price[0] = 0

  let match_limit = src_len - last_literals
  let ip_limit = src_len - mf_limit

  for cur = 0; cur < match_limit; cur = cur + 1 {
    let cur_price = ws.price[cur]
    if cur_price >= inf_cost {
      continue
    }
    let cur_ll = ws.litlen[cur]

    // 1. Literal edge: cur -> cur + 1
    let next_ll = cur_ll + 1
    let lit_price = cur_price + literal_step_cost(next_ll)
    if lit_price < ws.price[cur + 1] {
      ws.price[cur + 1] = lit_price
      ws.litlen[cur + 1] = next_ll
      ws.mlen[cur + 1] = 0
      ws.off[cur + 1] = 0
    }

    // 2. Match edges: cur -> cur + l for candidate matches
    if cur <= ip_limit {
      let num_cands = ws.hc.find_matches(
        src,
        cur,
        match_limit,
        max_attempts,
        ws.cand_len,
        ws.cand_off,
      )
      if num_cands > 0 {
        let mut prev_l = min_match
        for c = 0; c < num_cands; c = c + 1 {
          let max_c_len = ws.cand_len[c]
          let c_off = ws.cand_off[c]
          // Evaluate key lengths in [prev_l .. max_c_len]:
          // exact sub-lengths near thresholds (18, 273) plus max_c_len and short lengths
          let mut l = prev_l
          while l <= max_c_len {
            let m_price = cur_price + match_close_cost(cur_ll, l)
            let target = cur + l
            if m_price < ws.price[target] {
              ws.price[target] = m_price
              ws.litlen[target] = 0
              ws.mlen[target] = l
              ws.off[target] = c_off
            }
            if l < min_match + 14 || l >= max_c_len - 2 {
              l = l + 1
            } else if l + 16 < max_c_len {
              l = l + 16
            } else {
              l = max_c_len
            }
          }
          prev_l = max_c_len + 1
        }
      }
    }
  }

  // Pick optimal split point `end_match_pos` in [0 .. match_limit] where trailing
  // bytes [end_match_pos .. src_len) are emitted as last literals!
  let mut best_end = match_limit
  let mut best_total = inf_cost
  for pos = 0; pos <= match_limit; pos = pos + 1 {
    if ws.price[pos] < inf_cost && ws.mlen[pos] > 0 {
      let tail = src_len - pos
      if tail >= last_literals {
        let tail_cost = 1 + extra_varint_bytes(tail) + tail
        let total = ws.price[pos] + tail_cost
        if total < best_total {
          best_total = total
          best_end = pos
        }
      }
    }
  }

  if best_total >= inf_cost {
    // No matches beneficial: pure literal block
    return emit_lz4_last_literals(src, 0, src_len, out, 0)
  }

  // Backtrack from best_end to 0 collecting sequences in reverse
  let mut seq_count = 0
  let mut pos = best_end
  while pos > 0 {
    let ml = ws.mlen[pos]
    if ml > 0 {
      let off_val = ws.off[pos]
      let match_start = pos - ml
      let ll = ws.litlen[match_start]
      ws.seq_lits[seq_count] = ll
      ws.seq_offs[seq_count] = off_val
      ws.seq_mlens[seq_count] = ml
      seq_count = seq_count + 1
      pos = match_start - ll
    } else {
      // Should only happen if leading literals somehow remained; step back
      pos = pos - ws.litlen[pos]
    }
  }

  // Emit sequences forward
  let mut op = 0
  let mut src_pos = 0
  let mut k = seq_count - 1
  while k >= 0 {
    let ll = ws.seq_lits[k]
    let off_val = ws.seq_offs[k]
    let ml = ws.seq_mlens[k]
    op = emit_lz4_sequence(src, src_pos, ll, off_val, ml, out, op)
    src_pos = src_pos + ll + ml
    k = k - 1
  }
  emit_lz4_last_literals(src, src_pos, src_len - src_pos, out, op)
}
