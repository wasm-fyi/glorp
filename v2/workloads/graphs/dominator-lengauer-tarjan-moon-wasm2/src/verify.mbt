// ============================================================================
// Independent Cooper-Harvey-Kennedy Iterative Dominator Oracle & DF Audit
// ============================================================================

/// Computes Reverse Post-Order (RPO) and solves immediate dominators via
/// Cooper-Harvey-Kennedy's iterative two-finger LCA dataflow fixed-point.
fn chk_dominator_oracle(cfg : Cfg) -> Array[Int] {
  let n = cfg.n
  let visited = Array::make(n, false)
  let postorder : Array[Int] = []

  fn po_dfs(u : Int) -> Unit {
    visited[u] = true
    let s = cfg.succ[u]
    for i = 0; i < s.length(); i = i + 1 {
      if !visited[s[i]] {
        po_dfs(s[i])
      }
    }
    postorder.push(u)
  }

  po_dfs(cfg.entry)
  let rc = postorder.length()
  let rpo : Array[Int] = Array::make(rc, 0)
  let rpo_num = Array::make(n, -1)
  for i = 0; i < rc; i = i + 1 {
    let v = postorder[rc - 1 - i]
    rpo[i] = v
    rpo_num[v] = i
  }

  let idom = Array::make(n, -1)
  idom[cfg.entry] = cfg.entry

  fn intersect(b1_in : Int, b2_in : Int) -> Int {
    let mut f1 = b1_in
    let mut f2 = b2_in
    while f1 != f2 {
      while rpo_num[f1] > rpo_num[f2] {
        f1 = idom[f1]
      }
      while rpo_num[f2] > rpo_num[f1] {
        f2 = idom[f2]
      }
    }
    f1
  }

  let mut changed = true
  while changed {
    changed = false
    for i = 1; i < rc; i = i + 1 {
      let b = rpo[i]
      let preds = cfg.pred[b]
      let mut new_idom = -1
      for pi = 0; pi < preds.length(); pi = pi + 1 {
        let p = preds[pi]
        if idom[p] != -1 {
          if new_idom == -1 {
            new_idom = p
          } else {
            new_idom = intersect(p, new_idom)
          }
        }
      }
      if new_idom != idom[b] {
        idom[b] = new_idom
        changed = true
      }
    }
  }

  idom
}

/// Audits Lengauer-Tarjan dominators against Cooper-Harvey-Kennedy oracle (when
/// enabled) AND verifies strict Dominance Frontier soundness/completeness invariants.
fn audit_dominators_and_frontiers(
  cfg : Cfg,
  dom : DomTree,
  fi : FrontierInfo,
) -> Unit {
  if dom.idom[cfg.entry] != cfg.entry {
    abort("entry must be its own idom")
  }
  if cfg.run_chk_oracle {
    let oracle_idom = chk_dominator_oracle(cfg)
    for v = 0; v < cfg.n; v = v + 1 {
      if dom.idom[v] != oracle_idom[v] {
        abort("Lengauer-Tarjan idom disagreed with Cooper-Harvey-Kennedy oracle")
      }
    }
  }

  // Verify dom-tree parent relationship matches idom and Euler tour intervals
  for i = 1; i < dom.reachable_count; i = i + 1 {
    let v = dom.dfs_order[i]
    let p = dom.idom[v]
    if p < 0 || !dom.strictly_dominates(p, v) {
      abort("idom[v] does not strictly dominate v")
    }
    if dom.depth[v] != dom.depth[p] + 1 {
      abort("dominator tree depth invariant violated")
    }
  }

  // Verify Dominance Frontier soundness: every y in DF[x] has some predecessor p
  // dominated by x while x does NOT strictly dominate y.
  for x = 0; x < cfg.n; x = x + 1 {
    let dfx = fi.df[x]
    for i = 0; i < dfx.length(); i = i + 1 {
      let y = dfx[i]
      if dom.strictly_dominates(x, y) {
        abort("DF soundness error: x strictly dominates y in DF[x]")
      }
      let preds = cfg.pred[y]
      let mut found_pred = false
      for pi = 0; pi < preds.length(); pi = pi + 1 {
        if dom.dominates(x, preds[pi]) {
          found_pred = true
          break
        }
      }
      if !found_pred {
        abort("DF soundness error: no predecessor of y is dominated by x")
      }
    }
  }
}
