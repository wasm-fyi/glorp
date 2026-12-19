// Minato Zero-Suppressed Binary Decision Diagram (ZDD) Manager
//
// Variables are positive integers 1..N ordered with smaller index closer to root
// (top < child.top). Terminal 0 = Empty family {}, Terminal 1 = Base family {{}}.

pub struct ZddNode {
  top : Int
  lo : Int
  hi : Int
}

pub struct ZddManager {
  nodes : Array[ZddNode]
  unique : @hashmap.HashMap[UInt64, Int]
  union_cache : @hashmap.HashMap[UInt64, Int]
  inter_cache : @hashmap.HashMap[UInt64, Int]
  diff_cache : @hashmap.HashMap[UInt64, Int]
  delta_cache : @hashmap.HashMap[UInt64, Int]
  join_cache : @hashmap.HashMap[UInt64, Int]
  onset_cache : @hashmap.HashMap[UInt64, Int]
  offset_cache : @hashmap.HashMap[UInt64, Int]
  change_cache : @hashmap.HashMap[UInt64, Int]
  count_cache : @hashmap.HashMap[Int, UInt64]
  mut cache_hits : Int
}

pub fn ZddManager::new() -> ZddManager {
  let nodes = Array::new(capacity=4096)
  // 0: Empty, 1: Base
  nodes.push({ top: 0x7fffffff, lo: 0, hi: 0 })
  nodes.push({ top: 0x7fffffff, lo: 1, hi: 1 })
  {
    nodes,
    unique: @hashmap.new(capacity=4096),
    union_cache: @hashmap.new(capacity=2048),
    inter_cache: @hashmap.new(capacity=2048),
    diff_cache: @hashmap.new(capacity=2048),
    delta_cache: @hashmap.new(capacity=2048),
    join_cache: @hashmap.new(capacity=2048),
    onset_cache: @hashmap.new(capacity=1024),
    offset_cache: @hashmap.new(capacity=1024),
    change_cache: @hashmap.new(capacity=1024),
    count_cache: @hashmap.new(capacity=2048),
    cache_hits: 0,
  }
}

fn pack_node_key(top : Int, lo : Int, hi : Int) -> UInt64 {
  ((top.to_uint64() & 0xfffffUL) << 44) |
  ((lo.to_uint64() & 0x3fffffUL) << 22) |
  (hi.to_uint64() & 0x3fffffUL)
}

fn pack_pair(a : Int, b : Int) -> UInt64 {
  (a.to_uint64() << 32) | (b.to_uint64() & 0xffffffffUL)
}

pub fn ZddManager::mk(self : ZddManager, top : Int, lo : Int, hi : Int) -> Int {
  // ZDD zero-suppression rule: omit nodes whose 1-edge points to Empty (0)
  if hi == 0 {
    return lo
  }
  let key = pack_node_key(top, lo, hi)
  match self.unique.get(key) {
    Some(id) => {
      self.cache_hits = self.cache_hits + 1
      id
    }
    None => {
      let id = self.nodes.length()
      self.nodes.push({ top, lo, hi })
      self.unique.set(key, id)
      id
    }
  }
}

pub fn ZddManager::singleton(self : ZddManager, v : Int) -> Int {
  self.mk(v, 0, 1)
}

pub fn ZddManager::from_subset(self : ZddManager, vars : Array[Int]) -> Int {
  let mut cur = 1
  let mut i = vars.length() - 1
  while i >= 0 {
    cur = self.mk(vars[i], 0, cur)
    i = i - 1
  }
  cur
}

pub fn ZddManager::top_of(self : ZddManager, f : Int) -> Int {
  self.nodes[f].top
}

pub fn ZddManager::offset(self : ZddManager, f : Int, v : Int) -> Int {
  if f <= 1 {
    return f
  }
  let tf = self.nodes[f].top
  if tf > v {
    return f
  }
  if tf == v {
    return self.nodes[f].lo
  }
  let key = pack_pair(f, v)
  match self.offset_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let n = self.nodes[f]
  let res = self.mk(tf, self.offset(n.lo, v), self.offset(n.hi, v))
  self.offset_cache.set(key, res)
  res
}

pub fn ZddManager::onset(self : ZddManager, f : Int, v : Int) -> Int {
  if f <= 1 {
    return 0
  }
  let tf = self.nodes[f].top
  if tf > v {
    return 0
  }
  if tf == v {
    return self.nodes[f].hi
  }
  let key = pack_pair(f, v)
  match self.onset_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let n = self.nodes[f]
  let res = self.mk(tf, self.onset(n.lo, v), self.onset(n.hi, v))
  self.onset_cache.set(key, res)
  res
}

pub fn ZddManager::change(self : ZddManager, f : Int, v : Int) -> Int {
  if f == 0 {
    return 0
  }
  if f == 1 {
    return self.mk(v, 0, 1)
  }
  let tf = self.nodes[f].top
  if tf > v {
    return self.mk(v, 0, f)
  }
  if tf == v {
    let n = self.nodes[f]
    return self.mk(v, n.hi, n.lo)
  }
  let key = pack_pair(f, v)
  match self.change_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let n = self.nodes[f]
  let res = self.mk(tf, self.change(n.lo, v), self.change(n.hi, v))
  self.change_cache.set(key, res)
  res
}

pub fn ZddManager::union(self : ZddManager, f : Int, g : Int) -> Int {
  if f == 0 {
    return g
  }
  if g == 0 {
    return f
  }
  if f == g {
    return f
  }
  let a = if f < g { f } else { g }
  let b = if f < g { g } else { f }
  let key = pack_pair(a, b)
  match self.union_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let ta = self.nodes[a].top
  let tb = self.nodes[b].top
  let res = if ta < tb {
    let na = self.nodes[a]
    self.mk(ta, self.union(na.lo, b), na.hi)
  } else if tb < ta {
    let nb = self.nodes[b]
    self.mk(tb, self.union(a, nb.lo), nb.hi)
  } else {
    let na = self.nodes[a]
    let nb = self.nodes[b]
    self.mk(ta, self.union(na.lo, nb.lo), self.union(na.hi, nb.hi))
  }
  self.union_cache.set(key, res)
  res
}

pub fn ZddManager::intersect(self : ZddManager, f : Int, g : Int) -> Int {
  if f == 0 || g == 0 {
    return 0
  }
  if f == g {
    return f
  }
  let a = if f < g { f } else { g }
  let b = if f < g { g } else { f }
  let key = pack_pair(a, b)
  match self.inter_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let ta = self.nodes[a].top
  let tb = self.nodes[b].top
  let res = if ta < tb {
    self.intersect(self.nodes[a].lo, b)
  } else if tb < ta {
    self.intersect(a, self.nodes[b].lo)
  } else {
    let na = self.nodes[a]
    let nb = self.nodes[b]
    self.mk(ta, self.intersect(na.lo, nb.lo), self.intersect(na.hi, nb.hi))
  }
  self.inter_cache.set(key, res)
  res
}

pub fn ZddManager::diff(self : ZddManager, f : Int, g : Int) -> Int {
  if f == 0 || f == g {
    return 0
  }
  if g == 0 {
    return f
  }
  let key = pack_pair(f, g)
  match self.diff_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let tf = self.nodes[f].top
  let tg = self.nodes[g].top
  let res = if tf < tg {
    let nf = self.nodes[f]
    self.mk(tf, self.diff(nf.lo, g), nf.hi)
  } else if tg < tf {
    self.diff(f, self.nodes[g].lo)
  } else {
    let nf = self.nodes[f]
    let ng = self.nodes[g]
    self.mk(tf, self.diff(nf.lo, ng.lo), self.diff(nf.hi, ng.hi))
  }
  self.diff_cache.set(key, res)
  res
}

pub fn ZddManager::delta(self : ZddManager, f : Int, g : Int) -> Int {
  if f == 0 {
    return g
  }
  if g == 0 {
    return f
  }
  if f == g {
    return 0
  }
  let a = if f < g { f } else { g }
  let b = if f < g { g } else { f }
  let key = pack_pair(a, b)
  match self.delta_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let ta = self.nodes[a].top
  let tb = self.nodes[b].top
  let res = if ta < tb {
    let na = self.nodes[a]
    self.mk(ta, self.delta(na.lo, b), na.hi)
  } else if tb < ta {
    let nb = self.nodes[b]
    self.mk(tb, self.delta(a, nb.lo), nb.hi)
  } else {
    let na = self.nodes[a]
    let nb = self.nodes[b]
    self.mk(ta, self.delta(na.lo, nb.lo), self.delta(na.hi, nb.hi))
  }
  self.delta_cache.set(key, res)
  res
}

// Minato's unate cube set multiplication (cross-product join of families)
pub fn ZddManager::join(self : ZddManager, f : Int, g : Int) -> Int {
  if f == 0 || g == 0 {
    return 0
  }
  if f == 1 {
    return g
  }
  if g == 1 {
    return f
  }
  let a = if f < g { f } else { g }
  let b = if f < g { g } else { f }
  let key = pack_pair(a, b)
  match self.join_cache.get(key) {
    Some(res) => {
      self.cache_hits = self.cache_hits + 1
      return res
    }
    None => ()
  }
  let ta = self.nodes[a].top
  let tb = self.nodes[b].top
  let res = if ta < tb {
    let na = self.nodes[a]
    self.mk(ta, self.join(na.lo, b), self.join(na.hi, b))
  } else if tb < ta {
    let nb = self.nodes[b]
    self.mk(tb, self.join(a, nb.lo), self.join(a, nb.hi))
  } else {
    let na = self.nodes[a]
    let nb = self.nodes[b]
    let p00 = self.join(na.lo, nb.lo)
    let p10 = self.join(na.hi, nb.lo)
    let p01 = self.join(na.lo, nb.hi)
    let p11 = self.join(na.hi, nb.hi)
    let hi = self.union(self.union(p10, p01), p11)
    self.mk(ta, p00, hi)
  }
  self.join_cache.set(key, res)
  res
}

pub fn ZddManager::count(self : ZddManager, f : Int) -> UInt64 {
  if f == 0 {
    return 0UL
  }
  if f == 1 {
    return 1UL
  }
  match self.count_cache.get(f) {
    Some(c) => {
      self.cache_hits = self.cache_hits + 1
      return c
    }
    None => ()
  }
  let n = self.nodes[f]
  let c = self.count(n.lo) + self.count(n.hi)
  self.count_cache.set(f, c)
  c
}

// Restrict family f to subsets whose size <= max_k
pub fn ZddManager::restrict_max_size(
  self : ZddManager,
  f : Int,
  max_k : Int,
) -> Int {
  if f == 0 {
    return 0
  }
  if max_k < 0 {
    return 0
  }
  if f == 1 {
    return 1
  }
  let n = self.nodes[f]
  let lo = self.restrict_max_size(n.lo, max_k)
  let hi = self.restrict_max_size(n.hi, max_k - 1)
  self.mk(n.top, lo, hi)
}

// Restrict family f to subsets of exact cardinality k
pub fn ZddManager::restrict_exact_size(
  self : ZddManager,
  f : Int,
  k : Int,
) -> Int {
  if f == 0 || k < 0 {
    return 0
  }
  if f == 1 {
    return if k == 0 { 1 } else { 0 }
  }
  let n = self.nodes[f]
  let lo = self.restrict_exact_size(n.lo, k)
  let hi = self.restrict_exact_size(n.hi, k - 1)
  self.mk(n.top, lo, hi)
}

// Return (min_size, hash_of_first_subset) via multi-value tuple return
pub fn ZddManager::sample_summary(self : ZddManager, f : Int) -> (Int, UInt64) {
  if f == 0 {
    return (-1, 0UL)
  }
  if f == 1 {
    return (0, 0x9e3779b97f4a7c15UL)
  }
  let n = self.nodes[f]
  if n.lo != 0 && n.hi == 0 {
    return self.sample_summary(n.lo)
  }
  let (sz_hi, h_hi) = self.sample_summary(n.hi)
  let h_with_top = (h_hi ^ n.top.to_uint64()) * 1099511628211UL
  if n.lo == 0 {
    return (sz_hi + 1, h_with_top)
  }
  let (sz_lo, h_lo) = self.sample_summary(n.lo)
  if sz_lo <= sz_hi + 1 {
    (sz_lo, h_lo ^ h_with_top)
  } else {
    (sz_hi + 1, h_with_top ^ h_lo)
  }
}
