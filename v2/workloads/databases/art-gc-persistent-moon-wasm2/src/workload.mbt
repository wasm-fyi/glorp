// ============================================================================
// Deterministic OLTP + Hierarchical Path + 256-Fanout MVCC ART Workload
// ============================================================================

fn splitmix(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn make_bucket_key(prefix_len : Int, branch_byte : Int, tail_id : Int) -> FixedArray[Byte] {
  let k = FixedArray::make(prefix_len + 5, b'\x00')
  for i = 0; i < prefix_len; i = i + 1 {
    k[i] = (0x41 + (i % 13)).to_byte()
  }
  k[prefix_len] = (branch_byte & 0xFF).to_byte()
  k[prefix_len + 1] = ((tail_id >> 24) & 0xFF).to_byte()
  k[prefix_len + 2] = ((tail_id >> 16) & 0xFF).to_byte()
  k[prefix_len + 3] = ((tail_id >> 8) & 0xFF).to_byte()
  k[prefix_len + 4] = (tail_id & 0xFF).to_byte()
  k
}

fn run_art_workload() -> UInt64 {
  let mgr = EpochManager::new()
  let mut rng = 0xCAFEBABE12345678UL

  // Keep golden reference maps for sampled snapshots to prove strict CoW isolation
  let snap_records : Array[Array[(FixedArray[Byte], UInt64)]] = []
  let all_keys : Array[FixedArray[Byte]] = []

  // Epoch 1: Populate dense 256-fanout subtree (forces N4 -> N16 -> N48 -> N256)
  ignore(mgr.begin_epoch())
  for b = 0; b < 256; b = b + 1 {
    let k = make_bucket_key(6, b, b * 37 + 11)
    let v = (b.to_uint64() + 1UL) * 1000003UL
    ignore(mgr.put(k, v))
    all_keys.push(k)
  }
  let snap1 = mgr.commit_snapshot()

  let rec1 : Array[(FixedArray[Byte], UInt64)] = []
  for b = 0; b < 256; b = b + 16 {
    rec1.push((all_keys[b], (b.to_uint64() + 1UL) * 1000003UL))
  }
  snap_records.push(rec1)

  // Epoch 2: Variable-length prefix-overlapping hierarchical keys (exercises exact_slots & prefix splits)
  ignore(mgr.begin_epoch())
  let paths = [
    "/db",
    "/db/prod",
    "/db/prod/orders",
    "/db/prod/orders/2026",
    "/db/prod/orders/2026/01",
    "/db/prod/orders/2026/02",
    "/db/prod/users",
    "/db/prod/users/admin",
    "/db/stage",
    "/db/stage/orders",
    "/db/stage/metrics",
    "/cache/l1",
    "/cache/l1/hot",
    "/cache/l2",
  ]
  for i = 0; i < paths.length(); i = i + 1 {
    let k = make_ascii_key(paths[i])
    let v = 0xAA00UL + i.to_uint64() * 7919UL
    ignore(mgr.put(k, v))
    all_keys.push(k)
  }

  // Plus 480 composite 17-byte OLTP keys across 6 shards
  for i = 0; i < 480; i = i + 1 {
    rng = splitmix(rng)
    let shard = (i % 6).to_byte()
    let hi = ((i / 6).to_uint64() << 8) | (rng & 0xFFUL)
    let lo = rng
    let k = make_be_u64_key(shard, hi, lo)
    ignore(mgr.put(k, rng ^ 0x55555555UL))
    all_keys.push(k)
  }
  let snap2 = mgr.commit_snapshot()

  // Cross-check Epoch 2 keys against moonbitlang/core/hashmap
  let ref_map : @hashmap.HashMap[UInt64, UInt64] = @hashmap.new()
  for i = 0; i < all_keys.length(); i = i + 1 {
    let k = all_keys[i]
    match mgr.read_at(snap2, k) {
      Some(lf) => ref_map.set(hash_bytes(k), lf.val)
      None => return 0xDEAD0004UL
    }
  }
  let mut ref_xor = 0UL
  ref_map.each(fn(_kh, v) { ref_xor = ref_xor ^ v })

  // Epoch 3: Heavy CoW updates + deletes (including shrinking N256 -> N48 -> N16 -> N4)
  ignore(mgr.begin_epoch())
  let mut updated_cnt = 0
  let mut deleted_cnt = 0
  // Delete 230 of the 256-fanout keys to trigger N256 -> N48 -> N16 shrinking!
  for b = 0; b < 230; b = b + 1 {
    if mgr.del(all_keys[b]) {
      deleted_cnt = deleted_cnt + 1
    }
  }
  // Delete some prefix-sharing path keys
  if mgr.del(make_ascii_key("/db/prod/orders")) {
    deleted_cnt = deleted_cnt + 1
  }
  if mgr.del(make_ascii_key("/db/stage/orders")) {
    deleted_cnt = deleted_cnt + 1
  }
  // Update remaining keys with epoch-3 values
  for b = 230; b < 256; b = b + 1 {
    let v3 = (b.to_uint64() + 1UL) * 999983UL
    ignore(mgr.put(all_keys[b], v3))
    updated_cnt = updated_cnt + 1
  }
  for i = 270; i < 420; i = i + 1 {
    rng = splitmix(rng)
    ignore(mgr.put(all_keys[i], rng))
    updated_cnt = updated_cnt + 1
  }
  let snap3 = mgr.commit_snapshot()

  // Epoch 4: Re-insert sparse keys + multi-epoch time-travel verification
  ignore(mgr.begin_epoch())
  for i = 0; i < 120; i = i + 1 {
    rng = splitmix(rng)
    let k = make_be_u64_key(b'\x10', i.to_uint64(), rng)
    ignore(mgr.put(k, rng + 42UL))
  }
  let snap4 = mgr.commit_snapshot()

  // Verify Epoch 1 snapshot was NEVER mutated by Epoch 3 deletes or updates!
  let mut time_travel_ok = true
  for i = 0; i < snap_records[0].length(); i = i + 1 {
    let (k, expected_v) = snap_records[0][i]
    match mgr.read_at(snap1, k) {
      Some(lf) => {
        if lf.val != expected_v || lf.epoch != 1 {
          time_travel_ok = false
        }
      }
      None => time_travel_ok = false
    }
  }
  // Verify deleted key in Epoch 3 is absent in snap3, yet still present in snap2!
  let test_del_key = make_ascii_key("/db/prod/orders")
  match mgr.read_at(snap2, test_del_key) {
    Some(lf) => if lf.epoch != 2 { time_travel_ok = false }
    None => time_travel_ok = false
  }
  match mgr.read_at(snap3, test_del_key) {
    Some(_) => time_travel_ok = false
    None => ()
  }
  // Verify parent prefix "/db/prod" and child "/db/prod/orders/2026" still exist in snap3
  match mgr.read_at(snap3, make_ascii_key("/db/prod")) {
    None => time_travel_ok = false
    Some(_) => ()
  }
  match mgr.read_at(snap3, make_ascii_key("/db/prod/orders/2026")) {
    None => time_travel_ok = false
    Some(_) => ()
  }

  if !time_travel_ok {
    return 0xDEAD0001UL
  }

  // Collect node histogram across snap2 (has N256) and snap4 (shrunk + re-grown)
  let st2 = NodeStats::new()
  collect_stats(mgr.snapshots[snap2], st2)
  let st4 = NodeStats::new()
  collect_stats(mgr.snapshots[snap4], st4)

  if st2.n256 == 0 || st2.n4 == 0 || st2.n16 == 0 || st2.exact_slots == 0 {
    return 0xDEAD0002UL
  }

  // Lexicographic range scans across snapshots
  let lo = make_be_u64_key(b'\x00', 0UL, 0UL)
  let hi = make_ascii_key("~")
  let acc1 = ScanAcc::new()
  range_scan_rec(mgr.snapshots[snap1], lo, hi, acc1)
  let acc2 = ScanAcc::new()
  range_scan_rec(mgr.snapshots[snap2], lo, hi, acc2)
  let acc3 = ScanAcc::new()
  range_scan_rec(mgr.snapshots[snap3], lo, hi, acc3)
  let acc4 = ScanAcc::new()
  range_scan_rec(mgr.snapshots[snap4], lo, hi, acc4)

  if !acc1.order_ok || !acc2.order_ok || !acc3.order_ok || !acc4.order_ok {
    return 0xDEAD0003UL
  }

  let mut h = 14695981039346656037UL
  h = fnv_mix(h, acc1.hash)
  h = fnv_mix(h, acc1.count.to_uint64())
  h = fnv_mix(h, acc2.hash)
  h = fnv_mix(h, acc2.count.to_uint64())
  h = fnv_mix(h, acc3.hash)
  h = fnv_mix(h, acc3.count.to_uint64())
  h = fnv_mix(h, acc4.hash)
  h = fnv_mix(h, acc4.count.to_uint64())
  h = fnv_mix(h, st2.leaves.to_uint64())
  h = fnv_mix(h, st2.n4.to_uint64())
  h = fnv_mix(h, st2.n16.to_uint64())
  h = fnv_mix(h, st2.n48.to_uint64())
  h = fnv_mix(h, st2.n256.to_uint64())
  h = fnv_mix(h, st4.leaves.to_uint64())
  h = fnv_mix(h, st4.n4.to_uint64())
  h = fnv_mix(h, updated_cnt.to_uint64())
  h = fnv_mix(h, deleted_cnt.to_uint64())
  h = fnv_mix(h, ref_xor)
  h
}
