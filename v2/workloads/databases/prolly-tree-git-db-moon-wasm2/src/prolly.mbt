// WasmGC Content-Addressed Prolly Tree with Structural Diff & 3-Way Merge

pub struct Entry {
  key : UInt64
  val : UInt64
}

pub struct ChildRef {
  max_key : UInt64
  hash : UInt64
  count : Int
}

pub enum ProllyNode {
  Leaf(Array[Entry])
  Internal(Array[ChildRef])
}

pub struct ChunkStore {
  nodes : @hashmap.HashMap[UInt64, ProllyNode]
  mut dedup_hits : Int
  mut writes : Int
}

pub fn ChunkStore::new() -> ChunkStore {
  { nodes: @hashmap.HashMap::new(), dedup_hits: 0, writes: 0 }
}

fn hash_leaf(entries : Array[Entry]) -> UInt64 {
  let mut h = 0x100000001B3UL ^ entries.length().to_uint64()
  for i = 0; i < entries.length(); i = i + 1 {
    h = fnv_u64(h, entries[i].key)
    h = fnv_u64(h, entries[i].val)
  }
  mix64(h)
}

fn hash_internal(children : Array[ChildRef]) -> UInt64 {
  let mut h = 0xCBF29CE484222325UL ^ children.length().to_uint64()
  for i = 0; i < children.length(); i = i + 1 {
    h = fnv_u64(h, children[i].max_key)
    h = fnv_u64(h, children[i].hash)
    h = fnv_u64(h, children[i].count.to_uint64())
  }
  mix64(h)
}

fn ChunkStore::put_leaf(self : ChunkStore, entries : Array[Entry]) -> ChildRef {
  let h = hash_leaf(entries)
  if self.nodes.contains(h) {
    self.dedup_hits = self.dedup_hits + 1
  } else {
    self.nodes.set(h, ProllyNode::Leaf(entries))
    self.writes = self.writes + 1
  }
  let max_k = entries[entries.length() - 1].key
  { max_key: max_k, hash: h, count: entries.length() }
}

fn ChunkStore::put_internal(self : ChunkStore, children : Array[ChildRef]) -> ChildRef {
  let h = hash_internal(children)
  if self.nodes.contains(h) {
    self.dedup_hits = self.dedup_hits + 1
  } else {
    self.nodes.set(h, ProllyNode::Internal(children))
    self.writes = self.writes + 1
  }
  let mut total = 0
  for i = 0; i < children.length(); i = i + 1 {
    total = total + children[i].count
  }
  let max_k = children[children.length() - 1].max_key
  { max_key: max_k, hash: h, count: total }
}

pub fn build_prolly_tree(store : ChunkStore, sorted : Array[Entry]) -> UInt64 {
  if sorted.length() == 0 {
    let empty_ref = store.put_leaf([{ key: 0UL, val: 0UL }])
    return empty_ref.hash
  }

  let bh = Buzhash::new()
  let mut level_refs : Array[ChildRef] = []
  let mut chunk : Array[Entry] = []

  // Leaf level chunking via Buzhash rolling hash boundaries (target ~16 entries)
  for i = 0; i < sorted.length(); i = i + 1 {
    let e = sorted[i]
    chunk.push(e)
    if is_prolly_boundary(bh, e.key, e.val, chunk.length(), 6, 32, 15UL) ||
       i == sorted.length() - 1 {
      level_refs.push(store.put_leaf(chunk))
      chunk = []
      bh.reset()
    }
  }

  // Internal levels until single root chunk remains
  while level_refs.length() > 1 {
    let next_refs : Array[ChildRef] = []
    let mut ichunk : Array[ChildRef] = []
    bh.reset()
    for i = 0; i < level_refs.length(); i = i + 1 {
      let cr = level_refs[i]
      ichunk.push(cr)
      if is_prolly_boundary(bh, cr.max_key, cr.hash, ichunk.length(), 4, 24, 7UL) ||
         i == level_refs.length() - 1 {
        next_refs.push(store.put_internal(ichunk))
        ichunk = []
        bh.reset()
      }
    }
    level_refs = next_refs
  }

  level_refs[0].hash
}

pub fn prolly_get(store : ChunkStore, root_hash : UInt64, key : UInt64) -> UInt64? {
  let mut cur_hash = root_hash
  while true {
    match store.nodes.get(cur_hash) {
      None => return None
      Some(ProllyNode::Leaf(entries)) => {
        let mut lo = 0
        let mut hi = entries.length()
        while lo < hi {
          let mid = lo + (hi - lo) / 2
          let mk = entries[mid].key
          if mk == key {
            return Some(entries[mid].val)
          } else if mk < key {
            lo = mid + 1
          } else {
            hi = mid
          }
        }
        return None
      }
      Some(ProllyNode::Internal(children)) => {
        // Binary search first child with max_key >= key
        let mut lo = 0
        let mut hi = children.length()
        while lo < hi {
          let mid = lo + (hi - lo) / 2
          if children[mid].max_key < key {
            lo = mid + 1
          } else {
            hi = mid
          }
        }
        if lo >= children.length() {
          return None
        }
        cur_hash = children[lo].hash
      }
    }
  }
  None
}

pub fn prolly_collect_all(store : ChunkStore, hash : UInt64, out : Array[Entry]) -> Unit {
  match store.nodes.get(hash) {
    None => ()
    Some(ProllyNode::Leaf(entries)) => {
      for i = 0; i < entries.length(); i = i + 1 {
        out.push(entries[i])
      }
    }
    Some(ProllyNode::Internal(children)) => {
      for i = 0; i < children.length(); i = i + 1 {
        prolly_collect_all(store, children[i].hash, out)
      }
    }
  }
}

pub enum DiffKind {
  Added
  Removed
  Modified
}

pub struct DiffItem {
  kind : DiffKind
  key : UInt64
  old_val : UInt64
  new_val : UInt64
}

pub struct DiffStats {
  mut skipped_subtrees : Int
  items : Array[DiffItem]
}

fn diff_sorted_arrays(a : Array[Entry], b : Array[Entry], out : DiffStats) -> Unit {
  let mut i = 0
  let mut j = 0
  while i < a.length() && j < b.length() {
    if a[i].key == b[j].key {
      if a[i].val != b[j].val {
        out.items.push({ kind: DiffKind::Modified, key: a[i].key, old_val: a[i].val, new_val: b[j].val })
      }
      i = i + 1
      j = j + 1
    } else if a[i].key < b[j].key {
      out.items.push({ kind: DiffKind::Removed, key: a[i].key, old_val: a[i].val, new_val: 0UL })
      i = i + 1
    } else {
      out.items.push({ kind: DiffKind::Added, key: b[j].key, old_val: 0UL, new_val: b[j].val })
      j = j + 1
    }
  }
  while i < a.length() {
    out.items.push({ kind: DiffKind::Removed, key: a[i].key, old_val: a[i].val, new_val: 0UL })
    i = i + 1
  }
  while j < b.length() {
    out.items.push({ kind: DiffKind::Added, key: b[j].key, old_val: 0UL, new_val: b[j].val })
    j = j + 1
  }
}

// Structural hash-pruned diff between two Prolly Tree snapshots
pub fn prolly_diff(store : ChunkStore, hash_a : UInt64, hash_b : UInt64) -> DiffStats {
  let stats : DiffStats = { skipped_subtrees: 0, items: [] }
  if hash_a == hash_b {
    stats.skipped_subtrees = 1
    return stats
  }

  let left_entries : Array[Entry] = []
  let right_entries : Array[Entry] = []

  // Hash-prune identical top-level child subtrees if both roots are Internal
  match (store.nodes.get(hash_a), store.nodes.get(hash_b)) {
    (Some(ProllyNode::Internal(ca)), Some(ProllyNode::Internal(cb))) => {
      let common_set : @hashmap.HashMap[UInt64, Bool] = @hashmap.HashMap::new()
      for i = 0; i < ca.length(); i = i + 1 {
        common_set.set(ca[i].hash, true)
      }
      let cb_set : @hashmap.HashMap[UInt64, Bool] = @hashmap.HashMap::new()
      for j = 0; j < cb.length(); j = j + 1 {
        cb_set.set(cb[j].hash, true)
      }
      for i = 0; i < ca.length(); i = i + 1 {
        if cb_set.contains(ca[i].hash) {
          stats.skipped_subtrees = stats.skipped_subtrees + 1
        } else {
          prolly_collect_all(store, ca[i].hash, left_entries)
        }
      }
      for j = 0; j < cb.length(); j = j + 1 {
        if not(common_set.contains(cb[j].hash)) {
          prolly_collect_all(store, cb[j].hash, right_entries)
        }
      }
    }
    _ => {
      prolly_collect_all(store, hash_a, left_entries)
      prolly_collect_all(store, hash_b, right_entries)
    }
  }

  diff_sorted_arrays(left_entries, right_entries, stats)
  stats
}

// 3-Way Dolt-style structural merge: base -> (left, right)
pub fn prolly_three_way_merge(
  store : ChunkStore,
  base_hash : UInt64,
  left_hash : UInt64,
  right_hash : UInt64,
) -> (UInt64, Int) {
  let base_entries : Array[Entry] = []
  prolly_collect_all(store, base_hash, base_entries)

  let diff_l = prolly_diff(store, base_hash, left_hash)
  let diff_r = prolly_diff(store, base_hash, right_hash)

  let map : @hashmap.HashMap[UInt64, UInt64] = @hashmap.HashMap::new()
  let touched_left : @hashmap.HashMap[UInt64, Bool] = @hashmap.HashMap::new()
  for i = 0; i < base_entries.length(); i = i + 1 {
    map.set(base_entries[i].key, base_entries[i].val)
  }

  for i = 0; i < diff_l.items.length(); i = i + 1 {
    let d = diff_l.items[i]
    touched_left.set(d.key, true)
    match d.kind {
      DiffKind::Added | DiffKind::Modified => map.set(d.key, d.new_val)
      DiffKind::Removed => map.remove(d.key)
    }
  }

  let mut conflicts = 0
  for i = 0; i < diff_r.items.length(); i = i + 1 {
    let d = diff_r.items[i]
    if touched_left.contains(d.key) {
      conflicts = conflicts + 1
    } else {
      match d.kind {
        DiffKind::Added | DiffKind::Modified => map.set(d.key, d.new_val)
        DiffKind::Removed => map.remove(d.key)
      }
    }
  }

  // Collect keys and sort in deterministic order
  let merged : Array[Entry] = []
  map.each(fn(k, v) { merged.push({ key: k, val: v }) })
  merged.sort_by(fn(a, b) {
    if a.key < b.key { -1 } else if a.key > b.key { 1 } else { 0 }
  })

  let merged_root = build_prolly_tree(store, merged)
  (merged_root, conflicts)
}
