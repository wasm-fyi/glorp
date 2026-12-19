// ============================================================================
// Probabilistic Earley Chart Parser (Stolcke Prefix/Inside + Viterbi Tree)
// ============================================================================

///|
pub enum ParseTree {
  Leaf(Int)                    // terminal token
  Node(Int, Int, Array[ParseTree]) // (lhs_nt, rule_id, children)
}

///|
pub fn ParseTree::hash_tree(self : ParseTree, h0 : UInt64) -> UInt64 {
  let mut h = h0
  match self {
    Leaf(t) => {
      h = (h ^ (0x100UL + t.to_uint64())) * 1099511628211UL
      h
    }
    Node(lhs, rid, children) => {
      h = (h ^ (0x2000UL + lhs.to_uint64())) * 1099511628211UL
      h = (h ^ (0x30000UL + rid.to_uint64())) * 1099511628211UL
      h = (h ^ children.length().to_uint64()) * 1099511628211UL
      for i = 0; i < children.length(); i = i + 1 {
        h = children[i].hash_tree(h)
      }
      h
    }
  }
}

///|
pub fn ParseTree::node_count(self : ParseTree) -> Int {
  match self {
    Leaf(_) => 1
    Node(_, _, children) => {
      let mut s = 1
      for i = 0; i < children.length(); i = i + 1 {
        s = s + children[i].node_count()
      }
      s
    }
  }
}

///|
pub enum BackPtr {
  Init
  Scan(Int, Int)          // (prev_item_idx in chart[pos-1], token)
  Complete(Int, Int)      // (pred_item_idx in chart[origin], comp_item_idx in chart[pos])
}

///|
pub struct EarleyItem {
  rule_id : Int
  dot : Int
  origin : Int
  mut forward : Double    // prefix probability alpha
  mut inner : Double      // inside probability gamma (sum over derivations)
  mut viterbi : Double    // Viterbi max inside probability for this partial item
  mut bp : BackPtr
}

///|
pub struct EarleyResult {
  recognized : Bool
  total_inside : Double
  viterbi_prob : Double
  prefix_probs : Array[Double]
  total_items : Int
  best_tree : ParseTree?
}

///|
fn item_key(rule_id : Int, dot : Int, origin : Int) -> UInt64 {
  (rule_id.to_uint64() << 40) |
  (dot.to_uint64() << 20) |
  origin.to_uint64()
}

///|
fn reconstruct_item(
  g : Grammar,
  charts : Array[Array[EarleyItem]],
  pos : Int,
  idx : Int,
) -> Array[ParseTree] {
  let item = charts[pos][idx]
  if item.dot == 0 {
    return []
  }
  match item.bp {
    Init => []
    Scan(prev_idx, tok) => {
      let prefix = reconstruct_item(g, charts, pos - 1, prev_idx)
      prefix.push(Leaf(tok))
      prefix
    }
    Complete(pred_idx, comp_idx) => {
      let pred_item = charts[pos][idx]
      let comp_item = charts[pos][comp_idx]
      let pred_origin = comp_item.origin
      let prefix = reconstruct_item(g, charts, pred_origin, pred_idx)
      let child_children = reconstruct_item(g, charts, pos, comp_idx)
      let child_rule = g.rules[comp_item.rule_id]
      let child_node = Node(child_rule.lhs, comp_item.rule_id, child_children)
      let _ = pred_item
      prefix.push(child_node)
      prefix
    }
  }
}

///|
/// Run Stolcke-style Probabilistic Earley parser tracking:
///  - forward (prefix) probabilities at every token boundary
///  - inside sum probabilities (for ambiguous parses)
///  - Viterbi max-product parse tree backpointers
pub fn parse_earley(g : Grammar, tokens : Array[Int]) -> EarleyResult {
  let n = tokens.length()
  let charts : Array[Array[EarleyItem]] = []
  let key_maps : Array[@hashmap.HashMap[UInt64, Int]] = []
  for _i = 0; _i <= n; _i = _i + 1 {
    charts.push([])
    key_maps.push(@hashmap.HashMap::from_array([]))
  }

  let upsert_item = fn(
    pos : Int,
    rule_id : Int,
    dot : Int,
    origin : Int,
    add_fwd : Double,
    add_inner : Double,
    cand_vit : Double,
    cand_bp : BackPtr,
    queue : @deque.Deque[Int],
  ) -> Unit {
    let k = item_key(rule_id, dot, origin)
    match key_maps[pos].get(k) {
      Some(idx) => {
        let it = charts[pos][idx]
        let prev_fwd = it.forward
        let prev_in = it.inner
        it.forward = prev_fwd + add_fwd
        it.inner = prev_in + add_inner
        if cand_vit > it.viterbi {
          it.viterbi = cand_vit
          it.bp = cand_bp
        }
        // Re-enqueue if inside probability increased significantly (for unary cycles)
        if add_inner > 1.0e-18 * (if prev_in > 1.0e-300 { prev_in } else { 1.0 }) {
          queue.push_back(idx)
        }
      }
      None => {
        let idx = charts[pos].length()
        charts[pos].push({
          rule_id,
          dot,
          origin,
          forward: add_fwd,
          inner: add_inner,
          viterbi: cand_vit,
          bp: cand_bp,
        })
        key_maps[pos][k] = idx
        queue.push_back(idx)
      }
    }
  }

  let q0 : @deque.Deque[Int] = @deque.Deque::from_array([])
  let start_rules = g.rules_by_lhs[g.start_sym]
  for i = 0; i < start_rules.length(); i = i + 1 {
    let rid = start_rules[i]
    let p = g.rules[rid].prob
    upsert_item(0, rid, 0, 0, p, p, p, Init, q0)
  }

  let prefix_probs : Array[Double] = []
  let mut total_items = 0

  for pos = 0; pos <= n; pos = pos + 1 {
    let queue = if pos == 0 { q0 } else { @deque.Deque::from_array([]) }
    if pos > 0 {
      for idx = 0; idx < charts[pos].length(); idx = idx + 1 {
        queue.push_back(idx)
      }
    }

    // Track which non-terminals were already predicted at `pos`
    let predicted_nt = Array::make(g.num_nt, false)
    if pos == 0 {
      predicted_nt[g.start_sym] = true
    }
    // Track completion pairs already propagated with exact delta to avoid double-counting
    let completed_from_nt : Array[Array[Int]] = []
    for _nt = 0; _nt < g.num_nt; _nt = _nt + 1 {
      completed_from_nt.push([])
    }
    // Index items waiting for a given NT at `pos` (from earlier positions or `pos`)
    // plus record already-processed completions to keep probabilities exact.
    let done_completes : @hashmap.HashMap[UInt64, Double] = @hashmap.HashMap::from_array(
      [],
    )
    let done_viterbi : @hashmap.HashMap[UInt64, Double] = @hashmap.HashMap::from_array(
      [],
    )

    // Pre-pass: collect all items in charts[pos] created by scan from pos-1
    while queue.pop_front() is Some(idx) {
      let it = charts[pos][idx]
      let rule = g.rules[it.rule_id]
      if it.dot < rule.rhs.length() {
        match rule.rhs[it.dot] {
          NT(nt) =>
            if !predicted_nt[nt] {
              predicted_nt[nt] = true
              let nt_rules = g.rules_by_lhs[nt]
              for ri = 0; ri < nt_rules.length(); ri = ri + 1 {
                let crid = nt_rules[ri]
                let cp = g.rules[crid].prob
                upsert_item(pos, crid, 0, pos, cp, cp, cp, Init, queue)
              }
            }
          T(_) => ()
        }
      } else {
        // Completed item [rule.lhs -> ... ., origin] at pos
        let origin = it.origin
        let comp_lhs = rule.lhs
        let origin_chart = charts[origin]
        for oidx = 0; oidx < origin_chart.length(); oidx = oidx + 1 {
          let wait_it = origin_chart[oidx]
          let wait_rule = g.rules[wait_it.rule_id]
          if wait_it.dot < wait_rule.rhs.length() {
            match wait_rule.rhs[wait_it.dot] {
              NT(nt) =>
                if nt == comp_lhs {
                  let pair_key = (oidx.to_uint64() << 32) | idx.to_uint64()
                  let prev_contrib = match done_completes.get(pair_key) {
                    Some(v) => v
                    None => 0.0
                  }
                  let total_contrib = wait_it.inner * it.inner
                  let delta_in = total_contrib - prev_contrib
                  let prev_vit = match done_viterbi.get(pair_key) {
                    Some(v) => v
                    None => 0.0
                  }
                  let cand_vit = wait_it.viterbi * it.viterbi
                  if delta_in > 0.0 || cand_vit > prev_vit {
                    done_completes[pair_key] = total_contrib
                    if cand_vit > prev_vit {
                      done_viterbi[pair_key] = cand_vit
                    }
                    let delta_fwd = wait_it.forward * (it.inner - (prev_contrib / (if wait_it.inner > 0.0 { wait_it.inner } else { 1.0 })))
                    upsert_item(
                      pos,
                      wait_it.rule_id,
                      wait_it.dot + 1,
                      wait_it.origin,
                      if delta_fwd > 0.0 { delta_fwd } else { 0.0 },
                      if delta_in > 0.0 { delta_in } else { 0.0 },
                      cand_vit,
                      Complete(oidx, idx),
                      queue,
                    )
                  }
                }
              T(_) => ()
            }
          }
        }
      }
    }

    total_items = total_items + charts[pos].length()

    // Compute prefix probability mass at this boundary (sum of scanned forward probs)
    if pos > 0 {
      let mut psum = 0.0
      for i = 0; i < charts[pos].length(); i = i + 1 {
        match charts[pos][i].bp {
          Scan(_, _) => psum = psum + charts[pos][i].forward
          _ => ()
        }
      }
      prefix_probs.push(psum)
    }

    // Scan step into charts[pos + 1]
    if pos < n {
      let tok = tokens[pos]
      let next_q : @deque.Deque[Int] = @deque.Deque::from_array([])
      for idx = 0; idx < charts[pos].length(); idx = idx + 1 {
        let it = charts[pos][idx]
        let rule = g.rules[it.rule_id]
        if it.dot < rule.rhs.length() {
          match rule.rhs[it.dot] {
            T(t) =>
              if t == tok {
                upsert_item(
                  pos + 1,
                  it.rule_id,
                  it.dot + 1,
                  it.origin,
                  it.forward,
                  it.inner,
                  it.viterbi,
                  Scan(idx, tok),
                  next_q,
                )
              }
            NT(_) => ()
          }
        }
      }
    }
  }

  // Gather final completed start-symbol items in charts[n] with origin == 0
  let mut total_inside = 0.0
  let mut best_vit = 0.0
  let mut best_idx = -1
  let end_chart = charts[n]
  for i = 0; i < end_chart.length(); i = i + 1 {
    let it = end_chart[i]
    let rule = g.rules[it.rule_id]
    if rule.lhs == g.start_sym && it.origin == 0 && it.dot == rule.rhs.length() {
      total_inside = total_inside + it.inner
      if it.viterbi > best_vit {
        best_vit = it.viterbi
        best_idx = i
      }
    }
  }

  let best_tree = if best_idx >= 0 {
    let it = end_chart[best_idx]
    let rule = g.rules[it.rule_id]
    let children = reconstruct_item(g, charts, n, best_idx)
    Some(Node(rule.lhs, it.rule_id, children))
  } else {
    None
  }

  {
    recognized: best_idx >= 0,
    total_inside,
    viterbi_prob: best_vit,
    prefix_probs,
    total_items,
    best_tree,
  }
}
