fn fnv_u64(acc : UInt64, v : UInt64) -> UInt64 {
  (acc ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let mut m = Hamt::empty()
  let mut snap_500 = m
  let mut snap_1000 = m
  let mut snap_1500 = m

  // Build persistent HAMT up to 2000 keys, retaining structural snapshots
  for i = 0; i < 2000; i = i + 1 {
    let k = (i * 2654435) ^ (i >> 3)
    let v = (i.to_int64() << 24) | k.to_int64()
    m = m.assoc(k, v)
    if i == 499 {
      snap_500 = m
    } else if i == 999 {
      snap_1000 = m
    } else if i == 1499 {
      snap_1500 = m
    }
  }

  // Fork persistent branch A from snap_1000: update 300 keys, delete 200 keys
  let mut branch_a = snap_1000
  for i = 0; i < 300; i = i + 1 {
    let k = (i * 2654435) ^ (i >> 3)
    branch_a = branch_a.assoc(k, -1L * (i.to_int64() + 1L))
  }
  for i = 300; i < 500; i = i + 1 {
    let k = (i * 2654435) ^ (i >> 3)
    branch_a = branch_a.dissoc(k)
  }

  // Fork persistent branch B from snap_1000: insert 400 new keys + hash-collision bucket
  let mut branch_b = snap_1000
  for i = 2000; i < 2400; i = i + 1 {
    let k = (i * 2654435) ^ (i >> 3)
    branch_b = branch_b.assoc(k, i.to_int64() * 97L)
  }
  for c = 0; c < 32; c = c + 1 {
    branch_b = branch_b.assoc(1000000 + c, c.to_int64() * 131L + 7L)
  }
  // Dissoc half of the collision bucket to exercise collision -> leaf collapse
  for c = 0; c < 31; c = c + 1 {
    branch_b = branch_b.dissoc(1000000 + c)
  }

  // Verify persistence: snap_1000 still holds original values while branches diverged
  let mut checks = 0UL
  for i = 0; i < 500; i = i + 1 {
    let k = (i * 2654435) ^ (i >> 3)
    let expected_orig = (i.to_int64() << 24) | k.to_int64()
    if snap_1000.get(k) == Some(expected_orig) {
      checks = checks + 1UL
    }
  }

  // Exercise exception handling path via get_or_raise
  let mut exn_hits = 0UL
  let mut exn_misses = 0UL
  for i = 250; i < 350; i = i + 1 {
    let k = (i * 2654435) ^ (i >> 3)
    try {
      let v = branch_a.get_or_raise(k)
      exn_hits = exn_hits + (v.reinterpret_as_uint64() & 0xFFFFUL)
    } catch {
      KeyMissing(missing_k) => {
        exn_misses = exn_misses + 1UL + (missing_k.to_int64().reinterpret_as_uint64() & 7UL)
      }
    }
  }

  let mut acc = 14695981039346656037UL
  acc = fnv_u64(acc, snap_500.digest())
  acc = fnv_u64(acc, snap_1000.digest())
  acc = fnv_u64(acc, snap_1500.digest())
  acc = fnv_u64(acc, m.digest())
  acc = fnv_u64(acc, branch_a.digest())
  acc = fnv_u64(acc, branch_b.digest())
  acc = fnv_u64(acc, checks)
  acc = fnv_u64(acc, exn_hits)
  acc = fnv_u64(acc, exn_misses)
  acc
}
