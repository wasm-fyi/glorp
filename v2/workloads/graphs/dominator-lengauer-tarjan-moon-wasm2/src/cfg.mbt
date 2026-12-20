// ============================================================================
// Control-Flow Graph (CFG) Representation & Reverse CFG for Post-Dominators
// ============================================================================

priv struct Cfg {
  n : Int
  entry : Int
  succ : Array[Array[Int]]
  pred : Array[Array[Int]]
  edge_count : Int
  run_chk_oracle : Bool
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_mix_int(h : UInt64, v : Int) -> UInt64 {
  fnv_mix(h, v.to_uint64())
}

fn edge_key(u : Int, v : Int) -> UInt64 {
  (u.to_uint64() << 32) | (v.to_uint64() & 0xFFFFFFFFUL)
}

priv struct CfgBuilder {
  n : Int
  entry : Int
  run_chk_oracle : Bool
  seen : @hashmap.HashMap[UInt64, Bool]
  succ : Array[Array[Int]]
  pred : Array[Array[Int]]
  mut edge_count : Int
}

fn CfgBuilder::new(n : Int, entry : Int, run_chk_oracle : Bool) -> CfgBuilder {
  {
    n,
    entry,
    run_chk_oracle,
    seen: @hashmap.HashMap::new(),
    succ: Array::makei(n, fn(_) { [] }),
    pred: Array::makei(n, fn(_) { [] }),
    edge_count: 0,
  }
}

fn CfgBuilder::add_edge(self : CfgBuilder, u : Int, v : Int) -> Unit {
  if u < 0 || v < 0 || u >= self.n || v >= self.n {
    return
  }
  let k = edge_key(u, v)
  if self.seen.contains(k) {
    return
  }
  self.seen.set(k, true)
  self.succ[u].push(v)
  self.pred[v].push(u)
  self.edge_count = self.edge_count + 1
}

fn CfgBuilder::build(self : CfgBuilder) -> Cfg {
  {
    n: self.n,
    entry: self.entry,
    succ: self.succ,
    pred: self.pred,
    edge_count: self.edge_count,
    run_chk_oracle: self.run_chk_oracle,
  }
}

/// Constructs the reversed CFG augmented with a synthetic virtual exit node `n`
/// connected to all sink/exit blocks (so post-dominator computation covers
/// multi-exit CFGs cleanly).
fn Cfg::build_reverse_for_postdom(self : Cfg) -> Cfg {
  let rn = self.n + 1
  let vexit = self.n
  let rb = CfgBuilder::new(rn, vexit, false)
  let mut sink_count = 0
  for u = 0; u < self.n; u = u + 1 {
    if self.succ[u].is_empty() {
      rb.add_edge(vexit, u)
      sink_count = sink_count + 1
    } else {
      let s = self.succ[u]
      for i = 0; i < s.length(); i = i + 1 {
        rb.add_edge(s[i], u)
      }
    }
  }
  // If every block sits in an endless loop with no explicit sink, tie last block to vexit
  if sink_count == 0 && self.n > 0 {
    rb.add_edge(vexit, self.n - 1)
  }
  rb.build()
}
