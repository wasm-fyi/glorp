// ============================================================================
// Indexed TupleSet (Hash-Trie Indices) & Delta/Full/New Relation Sets
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_tuple(t : FixedArray[Int]) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < t.length(); i = i + 1 {
    h = fnv_mix(h, t[i].to_uint64())
  }
  h
}

fn tuple_eq(a : FixedArray[Int], b : FixedArray[Int]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

fn pack_pair(a : Int, b : Int) -> UInt64 {
  (a.to_uint64() << 32) | (b.to_uint64() & 0xFFFFFFFFUL)
}

priv struct TupleSet {
  arity : Int
  rows : Array[FixedArray[Int]]
  seen : @hashmap.HashMap[UInt64, Array[Int]]
  col0_idx : @hashmap.HashMap[Int, Array[Int]]
  col1_idx : @hashmap.HashMap[Int, Array[Int]]
  pair01_idx : @hashmap.HashMap[UInt64, Array[Int]]
}

fn TupleSet::new(arity : Int) -> TupleSet {
  {
    arity,
    rows: [],
    seen: @hashmap.from_array([]),
    col0_idx: @hashmap.from_array([]),
    col1_idx: @hashmap.from_array([]),
    pair01_idx: @hashmap.from_array([]),
  }
}

fn TupleSet::contains(self : TupleSet, t : FixedArray[Int]) -> Bool {
  let h = hash_tuple(t)
  match self.seen.get(h) {
    None => false
    Some(bucket) => {
      for i = 0; i < bucket.length(); i = i + 1 {
        if tuple_eq(self.rows[bucket[i]], t) {
          return true
        }
      }
      false
    }
  }
}

fn push_idx(m : @hashmap.HashMap[Int, Array[Int]], k : Int, row_idx : Int) -> Unit {
  match m.get(k) {
    Some(arr) => arr.push(row_idx)
    None => m.set(k, [row_idx])
  }
}

fn TupleSet::insert(self : TupleSet, t : FixedArray[Int]) -> Bool {
  if self.contains(t) {
    return false
  }
  let row_idx = self.rows.length()
  self.rows.push(t)

  let h = hash_tuple(t)
  match self.seen.get(h) {
    Some(b) => b.push(row_idx)
    None => self.seen.set(h, [row_idx])
  }

  if self.arity >= 1 {
    push_idx(self.col0_idx, t[0], row_idx)
  }
  if self.arity >= 2 {
    push_idx(self.col1_idx, t[1], row_idx)
    let pk = pack_pair(t[0], t[1])
    match self.pair01_idx.get(pk) {
      Some(arr) => arr.push(row_idx)
      None => self.pair01_idx.set(pk, [row_idx])
    }
  }
  true
}

fn TupleSet::clear(self : TupleSet) -> Unit {
  self.rows.clear()
  self.seen.clear()
  self.col0_idx.clear()
  self.col1_idx.clear()
  self.pair01_idx.clear()
}

// Indexed trie probe: given optional bound values for columns 0 and 1,
// returns matching row indices in this TupleSet (or None to iterate all rows).
fn TupleSet::probe_candidates(self : TupleSet, b0 : Int?, b1 : Int?) -> Array[Int]? {
  match (b0, b1) {
    (Some(v0), Some(v1)) => {
      if self.arity >= 2 {
        Some(self.pair01_idx.get(pack_pair(v0, v1)).unwrap_or([]))
      } else {
        Some(self.col0_idx.get(v0).unwrap_or([]))
      }
    }
    (Some(v0), None) => Some(self.col0_idx.get(v0).unwrap_or([]))
    (None, Some(v1)) => {
      if self.arity >= 2 {
        Some(self.col1_idx.get(v1).unwrap_or([]))
      } else {
        None
      }
    }
    (None, None) => None
  }
}

priv struct Relation {
  id : Int
  name : String
  arity : Int
  full : TupleSet
  delta : TupleSet
  new_set : TupleSet
}

fn Relation::new(id : Int, name : String, arity : Int) -> Relation {
  {
    id,
    name,
    arity,
    full: TupleSet::new(arity),
    delta: TupleSet::new(arity),
    new_set: TupleSet::new(arity),
  }
}

fn Relation::add_fact(self : Relation, t : FixedArray[Int]) -> Unit {
  ignore(self.full.insert(t))
  ignore(self.delta.insert(t))
}

fn Relation::propose_new(self : Relation, t : FixedArray[Int]) -> Bool {
  if self.full.contains(t) {
    return false
  }
  self.new_set.insert(t)
}

fn Relation::promote_delta(self : Relation) -> Int {
  self.delta.clear()
  let mut added = 0
  for i = 0; i < self.new_set.rows.length(); i = i + 1 {
    let t = self.new_set.rows[i]
    if self.full.insert(t) {
      ignore(self.delta.insert(t))
      added = added + 1
    }
  }
  self.new_set.clear()
  added
}
