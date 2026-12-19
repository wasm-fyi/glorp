// ============================================================================
// Indexed Relational Table (Total + Delta + Secondary Hash Indexes)
// ============================================================================

///|
fn hash_tuple(t : Array[Int]) -> UInt64 {
  let mut h : UInt64 = 14695981039346656037UL
  for i = 0; i < t.length(); i = i + 1 {
    h = (h ^ t[i].to_uint64()) * 1099511628211UL
  }
  h ^ (h >> 32)
}

///|
fn tuples_equal(a : Array[Int], b : Array[Int]) -> Bool {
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

///|
pub struct TupleStore {
  arity : Int
  rows : Array[Array[Int]]
  // Hash bucket table for deduplication
  dedup : @hashmap.HashMap[UInt64, Array[Int]]
  // Secondary single-column hash indexes: col_idx -> (value -> list of row indices)
  col_indexes : Array[@hashmap.HashMap[Int, Array[Int]]]
  // Pair-column hash index for columns (0, 1) when arity >= 2
  pair01_index : @hashmap.HashMap[UInt64, Array[Int]]
}

///|
pub fn TupleStore::new(arity : Int) -> TupleStore {
  let col_indexes : Array[@hashmap.HashMap[Int, Array[Int]]] = []
  for _c = 0; _c < arity; _c = _c + 1 {
    col_indexes.push(@hashmap.HashMap::from_array([]))
  }
  {
    arity,
    rows: [],
    dedup: @hashmap.HashMap::from_array([]),
    col_indexes,
    pair01_index: @hashmap.HashMap::from_array([]),
  }
}

///|
pub fn TupleStore::len(self : TupleStore) -> Int {
  self.rows.length()
}

///|
pub fn TupleStore::contains(self : TupleStore, tuple : Array[Int]) -> Bool {
  let h = hash_tuple(tuple)
  match self.dedup.get(h) {
    Some(bucket) => {
      for i = 0; i < bucket.length(); i = i + 1 {
        if tuples_equal(self.rows[bucket[i]], tuple) {
          return true
        }
      }
      false
    }
    None => false
  }
}

///|
pub fn TupleStore::insert(self : TupleStore, tuple : Array[Int]) -> Bool {
  let h = hash_tuple(tuple)
  match self.dedup.get(h) {
    Some(bucket) => {
      for i = 0; i < bucket.length(); i = i + 1 {
        if tuples_equal(self.rows[bucket[i]], tuple) {
          return false
        }
      }
      let rid = self.rows.length()
      self.rows.push(tuple)
      bucket.push(rid)
      self.index_row(rid, tuple)
      true
    }
    None => {
      let rid = self.rows.length()
      self.rows.push(tuple)
      self.dedup[h] = [rid]
      self.index_row(rid, tuple)
      true
    }
  }
}

///|
fn TupleStore::index_row(
  self : TupleStore,
  rid : Int,
  tuple : Array[Int],
) -> Unit {
  for c = 0; c < self.arity; c = c + 1 {
    let key = tuple[c]
    match self.col_indexes[c].get(key) {
      Some(list) => list.push(rid)
      None => self.col_indexes[c][key] = [rid]
    }
  }
  if self.arity >= 2 {
    let pk = (tuple[0].to_uint64() << 32) | (tuple[1].to_uint64() & 0xFFFFFFFFUL)
    match self.pair01_index.get(pk) {
      Some(list) => list.push(rid)
      None => self.pair01_index[pk] = [rid]
    }
  }
}

///|
pub fn TupleStore::lookup_col(
  self : TupleStore,
  col : Int,
  val : Int,
) -> Array[Int] {
  match self.col_indexes[col].get(val) {
    Some(list) => list
    None => []
  }
}

///|
pub fn TupleStore::lookup_pair01(
  self : TupleStore,
  v0 : Int,
  v1 : Int,
) -> Array[Int] {
  let pk = (v0.to_uint64() << 32) | (v1.to_uint64() & 0xFFFFFFFFUL)
  match self.pair01_index.get(pk) {
    Some(list) => list
    None => []
  }
}

///|
pub struct Relation {
  arity : Int
  total : TupleStore
  mut delta : TupleStore
  mut next_delta : TupleStore
}

///|
pub fn Relation::new(arity : Int) -> Relation {
  {
    arity,
    total: TupleStore::new(arity),
    delta: TupleStore::new(arity),
    next_delta: TupleStore::new(arity),
  }
}

///|
pub fn Relation::seed_fact(self : Relation, tuple : Array[Int]) -> Unit {
  if self.total.insert(tuple) {
    let _ = self.delta.insert(tuple)
  }
}

///|
pub fn Relation::stage_derived(self : Relation, tuple : Array[Int]) -> Bool {
  if self.total.contains(tuple) {
    return false
  }
  self.next_delta.insert(tuple)
}

///|
pub fn Relation::advance_round(self : Relation) -> Int {
  let added = self.next_delta.len()
  for i = 0; i < added; i = i + 1 {
    let _ = self.total.insert(self.next_delta.rows[i])
  }
  self.delta = self.next_delta
  self.next_delta = TupleStore::new(self.arity)
  added
}
