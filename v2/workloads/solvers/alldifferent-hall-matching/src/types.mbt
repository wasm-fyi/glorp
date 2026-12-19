pub struct Domain {
  mut lo : UInt64
  mut hi : UInt64
  mut size : Int
}

pub fn Domain::empty() -> Domain {
  { lo: 0UL, hi: 0UL, size: 0 }
}

pub fn Domain::range(n_vals : Int) -> Domain {
  let mut lo = 0UL
  let mut hi = 0UL
  if n_vals <= 64 {
    lo = if n_vals == 64 { 0xFFFF_FFFF_FFFF_FFFFUL } else { (1UL << n_vals) - 1UL }
  } else {
    lo = 0xFFFF_FFFF_FFFF_FFFFUL
    let rem = n_vals - 64
    hi = if rem >= 64 { 0xFFFF_FFFF_FFFF_FFFFUL } else { (1UL << rem) - 1UL }
  }
  { lo, hi, size: n_vals }
}

pub fn Domain::singleton(v : Int) -> Domain {
  if v < 64 {
    { lo: 1UL << v, hi: 0UL, size: 1 }
  } else {
    { lo: 0UL, hi: 1UL << (v - 64), size: 1 }
  }
}

pub fn Domain::contains(self : Domain, v : Int) -> Bool {
  if v < 64 {
    ((self.lo >> v) & 1UL) != 0UL
  } else {
    ((self.hi >> (v - 64)) & 1UL) != 0UL
  }
}

pub fn Domain::remove(self : Domain, v : Int) -> Bool {
  if v < 64 {
    let bit = 1UL << v
    if (self.lo & bit) != 0UL {
      self.lo = self.lo & (bit ^ 0xFFFF_FFFF_FFFF_FFFFUL)
      self.size = self.size - 1
      true
    } else {
      false
    }
  } else {
    let bit = 1UL << (v - 64)
    if (self.hi & bit) != 0UL {
      self.hi = self.hi & (bit ^ 0xFFFF_FFFF_FFFF_FFFFUL)
      self.size = self.size - 1
      true
    } else {
      false
    }
  }
}

pub fn Domain::first_val(self : Domain) -> Int {
  if self.lo != 0UL {
    self.lo.ctz()
  } else if self.hi != 0UL {
    64 + self.hi.ctz()
  } else {
    -1
  }
}

pub fn Domain::copy_from(self : Domain, other : Domain) -> Unit {
  self.lo = other.lo
  self.hi = other.hi
  self.size = other.size
}

pub struct BinaryNeq {
  u : Int
  v : Int
  offset : Int // forbids x[u] - x[v] == offset
}

pub struct CspInstance {
  name_id : Int
  n_vars : Int
  n_vals : Int
  init_doms : Array[Domain]
  alldiffs : Array[Array[Int]]
  neqs : Array[BinaryNeq]
}

pub struct SolverStats {
  mut hk_calls : Int
  mut scc_calls : Int
  mut pruned_edges : Int
  mut binary_pruned : Int
  mut nodes : Int
  mut backtracks : Int
  mut max_scc_count : Int
}

pub fn SolverStats::new() -> SolverStats {
  {
    hk_calls: 0,
    scc_calls: 0,
    pruned_edges: 0,
    binary_pruned: 0,
    nodes: 0,
    backtracks: 0,
    max_scc_count: 0,
  }
}
