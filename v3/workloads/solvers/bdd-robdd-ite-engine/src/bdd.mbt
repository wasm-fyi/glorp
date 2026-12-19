///|
/// Bryant Reduced Ordered Binary Decision Diagram (ROBDD) Engine:
/// - Unique node hash table enforcing canonical reduction (low != high)
/// - ITE triple computed cache with standard terminal & symmetry normalizations
/// - Linear-time model counting (sat_count via BigInt)
/// - Variable reordering via adjacent-level swapping & Rudell sifting

pub const BDD_FALSE : Int = 0
pub const BDD_TRUE : Int = 1

pub struct BddNode {
  var_id : Int // logical variable ID (0 .. num_vars - 1); -1 for terminals
  low : Int
  high : Int
}

pub struct IteCacheSlot {
  mut f : Int
  mut g : Int
  mut h : Int
  mut res : Int
}

pub struct BddManager {
  num_vars : Int
  // Variable ordering: level_of_var[var_id] = level (0 = top, num_vars-1 = bottom)
  // var_at_level[level] = var_id
  level_of_var : Array[Int]
  var_at_level : Array[Int]
  nodes : Array[BddNode]
  // Open-addressed unique table storing node IDs (-1 = empty)
  mut unique_table : Array[Int]
  mut unique_mask : Int
  // Direct-mapped ITE computed cache
  ite_cache : Array[IteCacheSlot]
  ite_mask : Int
  mut cache_hits : Int
  mut cache_misses : Int
  mut swaps_done : Int
}

fn hash3(a : Int, b : Int, c : Int) -> Int {
  let mut x = a * 73856093 + b * 19349663 + c * 83492791
  x = x ^ (x >> 16)
  x = x * 0x45d9f3b
  x = x ^ (x >> 16)
  x & 0x7FFF_FFFF
}

pub fn BddManager::new(num_vars : Int) -> BddManager {
  let level_of_var = Array::makei(num_vars, fn(i) { i })
  let var_at_level = Array::makei(num_vars, fn(i) { i })
  let nodes : Array[BddNode] = [
    { var_id: -1, low: 0, high: 0 },
    { var_id: -1, low: 1, high: 1 },
  ]
  let unique_cap = 16384
  let ite_cap = 16384
  let ite_cache = Array::makei(ite_cap, fn(_) { { f: -1, g: -1, h: -1, res: -1 } })
  {
    num_vars,
    level_of_var,
    var_at_level,
    nodes,
    unique_table: Array::make(unique_cap, -1),
    unique_mask: unique_cap - 1,
    ite_cache,
    ite_mask: ite_cap - 1,
    cache_hits: 0,
    cache_misses: 0,
    swaps_done: 0,
  }
}

fn BddManager::clear_ite_cache(self : BddManager) -> Unit {
  for i = 0; i < self.ite_cache.length(); i = i + 1 {
    self.ite_cache[i].f = -1
  }
}

fn BddManager::rebuild_unique_table(self : BddManager) -> Unit {
  let mut cap = self.unique_table.length()
  if self.nodes.length() * 2 > cap {
    cap = cap * 2
  }
  let tbl = Array::make(cap, -1)
  let mask = cap - 1
  for id = 2; id < self.nodes.length(); id = id + 1 {
    let nd = self.nodes[id]
    if nd.var_id < 0 {
      continue
    }
    let mut slot = hash3(nd.var_id, nd.low, nd.high) & mask
    while tbl[slot] >= 0 {
      slot = (slot + 1) & mask
    }
    tbl[slot] = id
  }
  self.unique_table = tbl
  self.unique_mask = mask
}

///|
/// Canonical unique-table lookup / creation (enforces Bryant reduction low != high).
pub fn BddManager::mk(
  self : BddManager,
  var_id : Int,
  low : Int,
  high : Int,
) -> Int {
  if low == high {
    return low
  }
  if self.nodes.length() * 2 >= self.unique_table.length() {
    self.rebuild_unique_table()
  }
  let mut slot = hash3(var_id, low, high) & self.unique_mask
  while true {
    let cur = self.unique_table[slot]
    if cur < 0 {
      let id = self.nodes.length()
      self.nodes.push({ var_id, low, high })
      self.unique_table[slot] = id
      return id
    }
    let nd = self.nodes[cur]
    if nd.var_id == var_id && nd.low == low && nd.high == high {
      return cur
    }
    slot = (slot + 1) & self.unique_mask
  }
  0
}

pub fn BddManager::var_bdd(self : BddManager, var_id : Int) -> Int {
  self.mk(var_id, BDD_FALSE, BDD_TRUE)
}

fn BddManager::node_level(self : BddManager, id : Int) -> Int {
  if id <= 1 {
    self.num_vars
  } else {
    self.level_of_var[self.nodes[id].var_id]
  }
}

///|
/// Bryant's ITE(f, g, h) recursive apply with terminal rules & computed cache.
pub fn BddManager::ite(
  self : BddManager,
  f : Int,
  g : Int,
  h : Int,
) -> Int {
  // Terminal base cases
  if f == BDD_TRUE {
    return g
  }
  if f == BDD_FALSE {
    return h
  }
  if g == h {
    return g
  }
  if g == BDD_TRUE && h == BDD_FALSE {
    return f
  }
  // Normalize ITE(f, f, h) -> ITE(f, 1, h); ITE(f, g, f) -> ITE(f, g, 0)
  let gg = if g == f { BDD_TRUE } else { g }
  let hh = if h == f { BDD_FALSE } else { h }

  let cslot = hash3(f, gg, hh) & self.ite_mask
  let entry = self.ite_cache[cslot]
  if entry.f == f && entry.g == gg && entry.h == hh {
    self.cache_hits = self.cache_hits + 1
    return entry.res
  }
  self.cache_misses = self.cache_misses + 1

  let lf = self.node_level(f)
  let lg = self.node_level(gg)
  let lh = self.node_level(hh)
  let mut top_lvl = lf
  if lg < top_lvl {
    top_lvl = lg
  }
  if lh < top_lvl {
    top_lvl = lh
  }
  let top_var = self.var_at_level[top_lvl]

  let (f0, f1) = if lf == top_lvl {
    (self.nodes[f].low, self.nodes[f].high)
  } else {
    (f, f)
  }
  let (g0, g1) = if lg == top_lvl {
    (self.nodes[gg].low, self.nodes[gg].high)
  } else {
    (gg, gg)
  }
  let (h0, h1) = if lh == top_lvl {
    (self.nodes[hh].low, self.nodes[hh].high)
  } else {
    (hh, hh)
  }

  let low = self.ite(f0, g0, h0)
  let high = self.ite(f1, g1, h1)
  let res = self.mk(top_var, low, high)

  entry.f = f
  entry.g = gg
  entry.h = hh
  entry.res = res
  res
}

pub fn BddManager::not(self : BddManager, f : Int) -> Int {
  self.ite(f, BDD_FALSE, BDD_TRUE)
}

pub fn BddManager::and2(self : BddManager, f : Int, g : Int) -> Int {
  self.ite(f, g, BDD_FALSE)
}

pub fn BddManager::or2(self : BddManager, f : Int, g : Int) -> Int {
  self.ite(f, BDD_TRUE, g)
}

pub fn BddManager::xor2(self : BddManager, f : Int, g : Int) -> Int {
  self.ite(f, self.not(g), g)
}

pub fn BddManager::equiv(self : BddManager, f : Int, g : Int) -> Int {
  self.ite(f, g, self.not(g))
}

pub fn BddManager::implies(self : BddManager, f : Int, g : Int) -> Int {
  self.ite(f, g, BDD_TRUE)
}

///|
/// Restrict `f` by setting `var_id = val`.
pub fn BddManager::restrict(
  self : BddManager,
  f : Int,
  var_id : Int,
  val : Bool,
) -> Int {
  if f <= 1 {
    return f
  }
  let target_lvl = self.level_of_var[var_id]
  let flvl = self.node_level(f)
  if flvl > target_lvl {
    return f
  }
  let nd = self.nodes[f]
  if flvl == target_lvl {
    return if val { nd.high } else { nd.low }
  }
  let l = self.restrict(nd.low, var_id, val)
  let h = self.restrict(nd.high, var_id, val)
  self.mk(nd.var_id, l, h)
}

///|
/// Existential quantification: exists var_id . f = f|0 OR f|1
pub fn BddManager::exists(self : BddManager, f : Int, var_id : Int) -> Int {
  let r0 = self.restrict(f, var_id, false)
  let r1 = self.restrict(f, var_id, true)
  self.or2(r0, r1)
}

///|
/// Linear-time exact satisfying assignment count over `self.num_vars` variables.
pub fn BddManager::sat_count(self : BddManager, root : Int) -> @bigint.BigInt {
  if root == BDD_FALSE {
    return 0N
  }
  let total_pow = 1N << self.num_vars
  if root == BDD_TRUE {
    return total_pow
  }

  let memo : Array[@bigint.BigInt?] = Array::make(self.nodes.length(), None)
  let rec_dfs : Array[(Int, Bool)] = [(root, false)]
  while !rec_dfs.is_empty() {
    let (id, post) = rec_dfs.pop().unwrap()
    if id <= 1 || memo[id] is Some(_) {
      continue
    }
    let nd = self.nodes[id]
    if !post {
      rec_dfs.push((id, true))
      if nd.high > 1 && memo[nd.high] is None {
        rec_dfs.push((nd.high, false))
      }
      if nd.low > 1 && memo[nd.low] is None {
        rec_dfs.push((nd.low, false))
      }
    } else {
      let cl = if nd.low == BDD_FALSE {
        0N
      } else if nd.low == BDD_TRUE {
        total_pow
      } else {
        memo[nd.low].unwrap()
      }
      let ch = if nd.high == BDD_FALSE {
        0N
      } else if nd.high == BDD_TRUE {
        total_pow
      } else {
        memo[nd.high].unwrap()
      }
      memo[id] = Some((cl + ch) >> 1)
    }
  }
  memo[root].unwrap()
}

///|
/// Count distinct reachable BDD nodes in DAG rooted at `root`.
pub fn BddManager::dag_size(self : BddManager, root : Int) -> Int {
  if root <= 1 {
    return 1
  }
  let visited = Array::make(self.nodes.length(), false)
  let stack : Array[Int] = [root]
  let mut cnt = 0
  while !stack.is_empty() {
    let id = stack.pop().unwrap()
    if visited[id] {
      continue
    }
    visited[id] = true
    cnt = cnt + 1
    if id > 1 {
      let nd = self.nodes[id]
      if !visited[nd.low] {
        stack.push(nd.low)
      }
      if !visited[nd.high] {
        stack.push(nd.high)
      }
    }
  }
  cnt
}

///|
/// Adjacent-level variable swap (level `lvl` and `lvl + 1`) in-place on DAG rooted at `roots`.
/// Updates `var_at_level` and `level_of_var` and returns new root IDs (preserving semantics).
pub fn BddManager::swap_adjacent_levels(
  self : BddManager,
  lvl : Int,
  roots : Array[Int],
) -> Array[Int] {
  let vx = self.var_at_level[lvl]
  let vy = self.var_at_level[lvl + 1]

  // Swap ordering tables first
  self.var_at_level[lvl] = vy
  self.var_at_level[lvl + 1] = vx
  self.level_of_var[vy] = lvl
  self.level_of_var[vx] = lvl + 1
  self.clear_ite_cache()
  self.swaps_done = self.swaps_done + 1

  // Memoized top-down transformation replacing every x-node above y-nodes by y-above-x
  let trans_memo : Array[Int] = Array::make(self.nodes.length(), -1)
  trans_memo[BDD_FALSE] = BDD_FALSE
  trans_memo[BDD_TRUE] = BDD_TRUE

  fn get_xy(id : Int, x_var : Int, y_var : Int, x_val : Bool, y_val : Bool) -> Int {
    if id <= 1 {
      return id
    }
    let nd = self.nodes[id]
    let cur = if nd.var_id == x_var {
      if x_val { nd.high } else { nd.low }
    } else {
      id
    }
    if cur <= 1 {
      return cur
    }
    let cnd = self.nodes[cur]
    if cnd.var_id == y_var {
      if y_val { cnd.high } else { cnd.low }
    } else {
      cur
    }
  }

  fn transform(id : Int) -> Int {
    if id <= 1 {
      return id
    }
    if id < trans_memo.length() && trans_memo[id] >= 0 {
      return trans_memo[id]
    }
    let nd = self.nodes[id]
    let v = nd.var_id
    let nl = self.level_of_var[v]
    let res = if v == vx {
      // Previously vx was at `lvl` above vy (`lvl+1`); now vy is above vx!
      let f00 = transform(get_xy(id, vx, vy, false, false))
      let f01 = transform(get_xy(id, vx, vy, false, true))
      let f10 = transform(get_xy(id, vx, vy, true, false))
      let f11 = transform(get_xy(id, vx, vy, true, true))
      let y0 = self.mk(vx, f00, f10)
      let y1 = self.mk(vx, f01, f11)
      self.mk(vy, y0, y1)
    } else if nl < lvl {
      let l2 = transform(nd.low)
      let h2 = transform(nd.high)
      self.mk(v, l2, h2)
    } else {
      id
    }
    if id < trans_memo.length() {
      trans_memo[id] = res
    }
    res
  }

  let out : Array[Int] = []
  for i = 0; i < roots.length(); i = i + 1 {
    out.push(transform(roots[i]))
  }
  out
}

///|
/// Rudell's greedy adjacent-swap sifting pass minimizing `dag_size(root)` while preserving `sat_count`.
pub fn BddManager::sift_minimize(self : BddManager, init_root : Int) -> Int {
  let mut root = init_root
  let mut best_size = self.dag_size(root)
  for pass = 0; pass < 2; pass = pass + 1 {
    ignore(pass)
    let mut improved = false
    for lvl = 0; lvl + 1 < self.num_vars; lvl = lvl + 1 {
      let cand_arr = self.swap_adjacent_levels(lvl, [root])
      let cand = cand_arr[0]
      let cand_size = self.dag_size(cand)
      if cand_size <= best_size {
        root = cand
        if cand_size < best_size {
          best_size = cand_size
          improved = true
        }
      } else {
        // Revert swap
        let rev_arr = self.swap_adjacent_levels(lvl, [cand])
        root = rev_arr[0]
      }
    }
    if !improved {
      break
    }
  }
  root
}
