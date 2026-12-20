// Dolt-style Commit Graph & Multi-Branch Prolly Tree Benchmark

pub struct Commit {
  id : UInt64
  parent1 : UInt64
  parent2 : UInt64
  tree_root : UInt64
  seq : Int
}

fn make_commit(
  commits : @hashmap.HashMap[UInt64, Commit],
  parent1 : UInt64,
  parent2 : UInt64,
  tree_root : UInt64,
  seq : Int,
) -> UInt64 {
  let id = mix64(fnv_u64(fnv_u64(parent1, parent2), tree_root ^ seq.to_uint64()))
  commits.set(id, { id, parent1, parent2, tree_root, seq })
  id
}

fn apply_edits(
  base : Array[Entry],
  updates : Array[(UInt64, UInt64)],
  deletes : Array[UInt64],
) -> Array[Entry] {
  let m : @hashmap.HashMap[UInt64, UInt64] = @hashmap.HashMap::new()
  for i = 0; i < base.length(); i = i + 1 {
    m.set(base[i].key, base[i].val)
  }
  for i = 0; i < updates.length(); i = i + 1 {
    let (k, v) = updates[i]
    m.set(k, v)
  }
  for i = 0; i < deletes.length(); i = i + 1 {
    m.remove(deletes[i])
  }
  let out : Array[Entry] = []
  m.each(fn(k, v) { out.push({ key: k, val: v }) })
  out.sort_by(fn(a, b) {
    if a.key < b.key { -1 } else if a.key > b.key { 1 } else { 0 }
  })
  out
}

pub fn benchmark() -> UInt64 {
  let store = ChunkStore::new()
  let commits : @hashmap.HashMap[UInt64, Commit] = @hashmap.HashMap::new()

  // 1. Build base commit with 3,200 sorted records
  let base_entries : Array[Entry] = []
  let mut cur_k = 1000UL
  for i = 0; i < 3200; i = i + 1 {
    cur_k = cur_k + 3UL + ((i.to_uint64() * 7UL) & 15UL)
    base_entries.push({ key: cur_k, val: mix64(cur_k ^ i.to_uint64()) })
  }
  let root0 = build_prolly_tree(store, base_entries)
  let c0 = make_commit(commits, 0UL, 0UL, root0, 1)

  // 2. Branch A: mutate 180 scattered keys, insert 120 new keys, delete 40 keys
  let upd_a : Array[(UInt64, UInt64)] = []
  let del_a : Array[UInt64] = []
  for i = 0; i < 180; i = i + 1 {
    let idx = (i * 17) % base_entries.length()
    upd_a.push((base_entries[idx].key, base_entries[idx].val ^ 0xAAAA_5555_1111_2222UL))
  }
  for i = 0; i < 120; i = i + 1 {
    let nk = 200000UL + i.to_uint64() * 13UL
    upd_a.push((nk, mix64(nk)))
  }
  for i = 0; i < 40; i = i + 1 {
    del_a.push(base_entries[i * 11 + 3].key)
  }
  let entries_a = apply_edits(base_entries, upd_a, del_a)
  let root_a = build_prolly_tree(store, entries_a)
  let ca = make_commit(commits, c0, 0UL, root_a, 2)

  // 3. Branch B: mutate a mostly disjoint set + a few overlapping conflict keys
  let upd_b : Array[(UInt64, UInt64)] = []
  let del_b : Array[UInt64] = []
  for i = 0; i < 160; i = i + 1 {
    let idx = (i * 19 + 5) % base_entries.length()
    upd_b.push((base_entries[idx].key, base_entries[idx].val ^ 0x3333_7777_9999_BBBBUL))
  }
  for i = 0; i < 90; i = i + 1 {
    let nk = 500000UL + i.to_uint64() * 29UL
    upd_b.push((nk, mix64(nk ^ 0x42UL)))
  }
  for i = 0; i < 30; i = i + 1 {
    del_b.push(base_entries[i * 23 + 9].key)
  }
  let entries_b = apply_edits(base_entries, upd_b, del_b)
  let root_b = build_prolly_tree(store, entries_b)
  let cb = make_commit(commits, c0, 0UL, root_b, 3)

  // 4. Structural diffs against base (exercises hash-pruned subtree skipping)
  let diff_a = prolly_diff(store, root0, root_a)
  let diff_b = prolly_diff(store, root0, root_b)

  // 5. Three-way structural merge into merge commit
  let (merged_root, conflicts) = prolly_three_way_merge(store, root0, root_a, root_b)
  let cm = make_commit(commits, ca, cb, merged_root, 4)

  // 6. Verify point lookups on merged Prolly Tree
  let mut acc = 0x9E3779B97F4A7C15UL
  let mut hits = 0
  for i = 0; i < 400; i = i + 1 {
    let idx = (i * 7) % base_entries.length()
    match prolly_get(store, merged_root, base_entries[idx].key) {
      Some(v) => {
        hits = hits + 1
        acc = fnv_u64(acc, v)
      }
      None => acc = fnv_u64(acc, 0xDEAD1UL)
    }
  }
  for i = 0; i < 120; i = i + 1 {
    let nk = 200000UL + i.to_uint64() * 13UL
    match prolly_get(store, merged_root, nk) {
      Some(v) => {
        hits = hits + 1
        acc = fnv_u64(acc, v)
      }
      None => ()
    }
  }

  acc = fnv_u64(acc, root0)
  acc = fnv_u64(acc, root_a)
  acc = fnv_u64(acc, root_b)
  acc = fnv_u64(acc, merged_root)
  acc = fnv_u64(acc, cm)
  acc = fnv_u64(acc, conflicts.to_uint64())
  acc = fnv_u64(acc, hits.to_uint64())
  acc = fnv_u64(acc, diff_a.items.length().to_uint64())
  acc = fnv_u64(acc, diff_b.items.length().to_uint64())
  acc = fnv_u64(acc, diff_a.skipped_subtrees.to_uint64())
  acc = fnv_u64(acc, diff_b.skipped_subtrees.to_uint64())
  acc = fnv_u64(acc, store.dedup_hits.to_uint64())
  acc = fnv_u64(acc, store.writes.to_uint64())
  acc
}
