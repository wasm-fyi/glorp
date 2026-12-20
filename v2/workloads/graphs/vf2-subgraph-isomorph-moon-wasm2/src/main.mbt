// ============================================================================
// Exported Benchmark Entrypoint: VF2 Subgraph Isomorphism & Monomorphism
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_mix_int(h : UInt64, v : Int) -> UInt64 {
  fnv_mix(h, v.to_uint64())
}

fn hash_matches(h0 : UInt64, matches : Array[Array[Int]]) -> UInt64 {
  let mut h = fnv_mix_int(h0, matches.length())
  for i = 0; i < matches.length(); i = i + 1 {
    let m = matches[i]
    for j = 0; j < m.length(); j = j + 1 {
      h = fnv_mix_int(h, m[j])
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let corpus = build_corpus()
  let mut hash = 14695981039346656037UL

  for ti = 0; ti < corpus.length(); ti = ti + 1 {
    let task = corpus[ti]

    let ind_res = run_vf2(task.pattern, task.target, Induced, 32)
    for i = 0; i < ind_res.matches.length(); i = i + 1 {
      if !verify_mapping(task.pattern, task.target, ind_res.matches[i], true) {
        abort("invalid induced VF2 match")
      }
    }
    if task.expect_induced_nonzero && ind_res.matches.length() == 0 {
      abort("expected induced VF2 matches")
    }

    let mono_res = run_vf2(task.pattern, task.target, Monomorphism, 32)
    for i = 0; i < mono_res.matches.length(); i = i + 1 {
      if !verify_mapping(task.pattern, task.target, mono_res.matches[i], false) {
        abort("invalid monomorphism VF2 match")
      }
    }
    if task.expect_mono_nonzero && mono_res.matches.length() == 0 {
      abort("expected monomorphism VF2 matches")
    }
    if !task.expect_mono_nonzero && mono_res.matches.length() != 0 {
      abort("expected zero matches for impossible pattern")
    }
    // Every induced match is also a valid monomorphism
    if mono_res.matches.length() < ind_res.matches.length() &&
      mono_res.matches.length() < 32 {
      abort("monomorphism count smaller than induced count")
    }

    hash = hash_matches(hash, ind_res.matches)
    hash = fnv_mix_int(hash, ind_res.states_explored)
    hash = fnv_mix_int(hash, ind_res.pruned_checks)
    hash = hash_matches(hash, mono_res.matches)
    hash = fnv_mix_int(hash, mono_res.states_explored)
    hash = fnv_mix_int(hash, mono_res.pruned_checks)
  }

  // Also test BFS reachability via Deque on pattern 0 to verify connected component invariants
  let q : @deque.Deque[Int] = @deque.Deque([], capacity=16)
  q.push_back(0)
  let vis = Array::make(corpus[0].pattern.n, false)
  vis[0] = true
  let mut cnt = 0
  while !q.is_empty() {
    let u = q.pop_front().unwrap()
    cnt = cnt + 1
    let nbrs = corpus[0].pattern.out_adj[u]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let w = nbrs[i].to
      if !vis[w] {
        vis[w] = true
        q.push_back(w)
      }
    }
  }
  hash = fnv_mix_int(hash, cnt)

  hash
}
