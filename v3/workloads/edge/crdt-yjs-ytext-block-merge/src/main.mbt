fn next_rng(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn mix64(h : UInt64, x : UInt64) -> UInt64 {
  let mut z = h ^ x
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn hash_str(h0 : UInt64, s : String) -> UInt64 {
  let mut h = h0
  for i = 0; i < s.length(); i = i + 1 {
    let ch = s.get_char(i).unwrap().to_int().to_uint64()
    h = (h ^ ch) * 1099511628211UL
  }
  h
}

pub fn benchmark() -> UInt64 {
  let replicas : Array[YDoc] = [
    YDoc::new(101),
    YDoc::new(202),
    YDoc::new(303),
    YDoc::new(404),
  ]
  let tokens : Array[String] = [
    "edge-", "quic/", "pop:", "route[", "wasm3", "gc;", "node=", "sync!",
    "alpha", "beta_", "gamma", "delta",
  ]

  let all_ops : Array[YOp] = []
  let mut rng : UInt64 = 0x594a535954455854UL

  // Seed shared initial document header on replica 0 and broadcast
  let init_op = replicas[0].local_insert(0, "cfg://edge-pop/v3/routing-table\n")
  all_ops.push(init_op)
  for r = 1; r < 4; r = r + 1 {
    replicas[r].apply_remote(init_op)
  }

  // 8 sync rounds, each replica performs 18 local edits (inserts, mid-block splits, deletes)
  for round = 0; round < 8; round = round + 1 {
    let round_ops : Array[YOp] = []
    for r = 0; r < 4; r = r + 1 {
      for step = 0; step < 18; step = step + 1 {
        rng = next_rng(rng)
        let len = replicas[r].live_len()
        if (rng % 5UL) == 0UL && len > 12 {
          let pos = ((rng >> 8) & 0x7FFFFFFFUL).to_int() % (len - 4)
          let del_len = 1 + (((rng >> 16) & 0x7FFFFFFFUL).to_int() % 4)
          let dops = replicas[r].local_delete(pos, del_len)
          for k = 0; k < dops.length(); k = k + 1 {
            round_ops.push(dops[k])
            all_ops.push(dops[k])
          }
        } else {
          let pos = if len == 0 {
            0
          } else {
            ((rng >> 8) & 0x7FFFFFFFUL).to_int() % (len + 1)
          }
          let tok = tokens[((rng >> 20) & 0x7FFFFFFFUL).to_int() % tokens.length()]
          let op = replicas[r].local_insert(pos, tok)
          round_ops.push(op)
          all_ops.push(op)
        }
      }
    }

    // Broadcast round_ops across all 4 replicas in round-dependent order
    for r = 0; r < 4; r = r + 1 {
      if (round % 2) == 0 {
        for k = 0; k < round_ops.length(); k = k + 1 {
          replicas[r].apply_remote(round_ops[k])
        }
      } else {
        let mut k = round_ops.length() - 1
        while k >= 0 {
          replicas[r].apply_remote(round_ops[k])
          k = k - 1
        }
      }
    }
  }

  // Independent convergence check on two fresh observer docs receiving all_ops in opposite shuffled orders
  let doc_fwd = YDoc::new(900)
  let doc_rev = YDoc::new(901)

  for i = 0; i < all_ops.length(); i = i + 1 {
    doc_fwd.apply_remote(all_ops[i])
  }
  let mut j = all_ops.length() - 1
  while j >= 0 {
    doc_rev.apply_remote(all_ops[j])
    j = j - 1
  }

  let text0 = replicas[0].to_string()
  let text1 = replicas[1].to_string()
  let text_fwd = doc_fwd.to_string()
  let text_rev = doc_rev.to_string()

  let converged_replicas : UInt64 = if text0 == text1 && text1 == replicas[2].to_string() {
    1UL
  } else {
    0UL
  }
  let converged_observers : UInt64 = if text_fwd == text_rev { 1UL } else { 0UL }
  let (blocks, tombstones) = doc_fwd.block_stats()

  let mut h : UInt64 = 14695981039346656037UL
  h = hash_str(h, text0)
  h = hash_str(h, text_fwd)
  h = mix64(h, converged_replicas)
  h = mix64(h, converged_observers)
  h = mix64(h, blocks.to_uint64())
  h = mix64(h, tombstones.to_uint64())
  h = mix64(h, doc_fwd.split_count.to_uint64())
  h = mix64(h, doc_fwd.conflict_count.to_uint64())
  h = mix64(h, doc_fwd.get_clock(101).to_uint64())
  h = mix64(h, doc_fwd.get_clock(202).to_uint64())
  h = mix64(h, doc_fwd.get_clock(303).to_uint64())
  h = mix64(h, doc_fwd.get_clock(404).to_uint64())
  h
}
