pub struct Dom64 {
  mut bits : UInt64
  mut size : Int
}

pub fn Dom64::new(bits : UInt64) -> Dom64 {
  { bits, size: bits.popcnt() }
}

pub fn Dom64::singleton(v : Int) -> Dom64 {
  { bits: 1UL << v, size: 1 }
}

pub fn Dom64::contains(self : Dom64, v : Int) -> Bool {
  ((self.bits >> v) & 1UL) != 0UL
}

pub fn Dom64::remove(self : Dom64, v : Int) -> Bool {
  let mask = 1UL << v
  if (self.bits & mask) != 0UL {
    self.bits = self.bits & (mask ^ 0xFFFF_FFFF_FFFF_FFFFUL)
    self.size = self.size - 1
    true
  } else {
    false
  }
}

pub fn Dom64::first(self : Dom64) -> Int {
  if self.bits == 0UL {
    -1
  } else {
    self.bits.ctz()
  }
}

pub fn Dom64::clone(self : Dom64) -> Dom64 {
  { bits: self.bits, size: self.size }
}

pub struct CircuitInstance {
  id : Int
  n : Int
  init_doms : Array[Dom64]
  costs : Array[Int] // n * n flattened
}

pub struct CircuitState {
  n : Int
  doms : Array[Dom64]
  fixed_next : Array[Int]
  fixed_prev : Array[Int]
  origin : Array[Int]
  end_node : Array[Int]
  chain_len : Array[Int]
}

pub fn CircuitState::from_instance(inst : CircuitInstance) -> CircuitState {
  let n = inst.n
  let doms = Array::makei(n, fn(i) { inst.init_doms[i].clone() })
  // Remove self-loops if n > 1
  if n > 1 {
    for i = 0; i < n; i = i + 1 {
      let _ = doms[i].remove(i)
    }
  }
  {
    n,
    doms,
    fixed_next: Array::make(n, -1),
    fixed_prev: Array::make(n, -1),
    origin: Array::makei(n, fn(i) { i }),
    end_node: Array::makei(n, fn(i) { i }),
    chain_len: Array::make(n, 1),
  }
}

pub fn CircuitState::snapshot(self : CircuitState) -> CircuitState {
  {
    n: self.n,
    doms: Array::makei(self.n, fn(i) { self.doms[i].clone() }),
    fixed_next: Array::makei(self.n, fn(i) { self.fixed_next[i] }),
    fixed_prev: Array::makei(self.n, fn(i) { self.fixed_prev[i] }),
    origin: Array::makei(self.n, fn(i) { self.origin[i] }),
    end_node: Array::makei(self.n, fn(i) { self.end_node[i] }),
    chain_len: Array::makei(self.n, fn(i) { self.chain_len[i] }),
  }
}

pub fn CircuitState::restore(self : CircuitState, snap : CircuitState) -> Unit {
  for i = 0; i < self.n; i = i + 1 {
    self.doms[i].bits = snap.doms[i].bits
    self.doms[i].size = snap.doms[i].size
    self.fixed_next[i] = snap.fixed_next[i]
    self.fixed_prev[i] = snap.fixed_prev[i]
    self.origin[i] = snap.origin[i]
    self.end_node[i] = snap.end_node[i]
    self.chain_len[i] = snap.chain_len[i]
  }
}

pub struct CircuitStats {
  mut subtour_prunes : Int
  mut singleton_prunes : Int
  mut indegree_forces : Int
  mut scc_checks : Int
  mut scc_fails : Int
  mut lb_prunes : Int
  mut nodes : Int
  mut backtracks : Int
}

pub fn CircuitStats::new() -> CircuitStats {
  {
    subtour_prunes: 0,
    singleton_prunes: 0,
    indegree_forces: 0,
    scc_checks: 0,
    scc_fails: 0,
    lb_prunes: 0,
    nodes: 0,
    backtracks: 0,
  }
}
