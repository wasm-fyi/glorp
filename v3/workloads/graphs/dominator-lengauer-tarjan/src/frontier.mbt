// ============================================================================
// Cytron et al. Dominance Frontiers & Iterated Dominance Frontier (SSA Phi)
// ============================================================================

priv struct FrontierInfo {
  df : Array[Array[Int]]
  total_df_size : Int
}

/// Computes exact Dominance Frontiers DF[u] for every reachable node using the
/// Cooper-Harvey-Kennedy bottom-up walk over join points (|pred| >= 2).
fn compute_dominance_frontiers(cfg : Cfg, dom : DomTree) -> FrontierInfo {
  let n = cfg.n
  let df : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  let seen_stamp = Array::make(n, -1)
  let mut total_size = 0

  for b = 0; b < n; b = b + 1 {
    if dom.semi_num[b] < 0 {
      continue
    }
    let preds = cfg.pred[b]
    // Count reachable predecessors
    let mut rpreds = 0
    for i = 0; i < preds.length(); i = i + 1 {
      if dom.semi_num[preds[i]] >= 0 {
        rpreds = rpreds + 1
      }
    }
    if rpreds < 2 {
      continue
    }
    let stop = dom.idom[b]
    for i = 0; i < preds.length(); i = i + 1 {
      let mut runner = preds[i]
      if dom.semi_num[runner] < 0 {
        continue
      }
      while runner != stop && runner != -1 {
        if seen_stamp[runner] != b {
          seen_stamp[runner] = b
          df[runner].push(b)
          total_size = total_size + 1
        }
        if runner == dom.entry {
          break
        }
        runner = dom.idom[runner]
      }
    }
  }

  { df, total_df_size: total_size }
}

/// Computes Iterated Dominance Frontier IDF(def_blocks) for SSA phi placement.
fn compute_iterated_df(
  n : Int,
  dom : DomTree,
  fi : FrontierInfo,
  def_blocks : Array[Int],
) -> Array[Int] {
  let in_idf = Array::make(n, false)
  let in_work = Array::make(n, false)
  let work : @deque.Deque[Int] = @deque.Deque::new()

  for i = 0; i < def_blocks.length(); i = i + 1 {
    let b = def_blocks[i]
    if b >= 0 && b < n && dom.semi_num[b] >= 0 && !in_work[b] {
      in_work[b] = true
      work.push_back(b)
    }
  }

  let phi_blocks : Array[Int] = []
  while !work.is_empty() {
    match work.pop_front() {
      Some(x) => {
        let dfx = fi.df[x]
        for i = 0; i < dfx.length(); i = i + 1 {
          let y = dfx[i]
          if !in_idf[y] {
            in_idf[y] = true
            phi_blocks.push(y)
            if !in_work[y] {
              in_work[y] = true
              work.push_back(y)
            }
          }
        }
      }
      None => break
    }
  }
  phi_blocks
}
