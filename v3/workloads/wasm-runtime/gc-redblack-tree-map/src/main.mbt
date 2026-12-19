fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn benchmark() -> UInt64 {
  let mut digest = 0xcbf29ce484222325UL
  let tel = Buffer()

  for round = 0; round < 3; round = round + 1 {
    let mut tree : RbTree[Int, Int64] = RbTree::empty()
    let ref_map : @hashmap.HashMap[Int, Int64] = HashMap([], capacity=2048)
    let snapshots : Array[RbTree[Int, Int64]] = Array(capacity=16)

    let mut rng = 0x517cc1b727220a95UL + round.to_uint64() * 0x9e3779b97f4a7c15UL

    // Phase 1: Insert 1,600 keys (pseudorandom + sequential clusters) with persistent snapshots
    for i = 0; i < 1600; i = i + 1 {
      rng = splitmix64(rng)
      let k = if i % 5 == 0 {
        i * 3
      } else {
        (rng & 0x3fffUL).to_int()
      }
      let v = (rng >> 8).reinterpret_as_int64() ^ i.to_int64()
      tree = tree.insert(k, v)
      ref_map.set(k, v)
      if i % 200 == 199 {
        snapshots.push(tree)
      }
    }

    let bh1 = verify_rb_invariants(tree)
    let sz1 = tree.size()
    if sz1 != ref_map.length() {
      abort("RB size mismatch after inserts")
    }

    // Phase 2: Delete ~600 keys using Kahrs functional deletion & verify invariants
    let keys_to_del = Array(capacity=700)
    let mut idx = 0
    ref_map.each(fn(k, _) {
      if idx % 3 == 0 {
        keys_to_del.push(k)
      }
      idx = idx + 1
    })

    for i = 0; i < keys_to_del.length(); i = i + 1 {
      let k = keys_to_del[i]
      tree = tree.remove(k)
      ref_map.remove(k)
    }

    let bh2 = verify_rb_invariants(tree)
    let sz2 = tree.size()
    if sz2 != ref_map.length() {
      abort("RB size mismatch after deletes")
    }

    // Cross-check every remaining key in ref_map and verify deleted keys are absent
    ref_map.each(fn(k, expected_v) {
      match tree.lookup(k) {
        Some(actual_v) =>
          if actual_v != expected_v {
            abort("RB lookup value mismatch")
          }
        None => abort("RB missing live key")
      }
    })
    for i = 0; i < keys_to_del.length(); i = i + 1 {
      match tree.lookup(keys_to_del[i]) {
        Some(_) => abort("RB deleted key still present")
        None => ()
      }
    }

    // Verify historical snapshot still has its original size & invariants
    let snap0 = snapshots[0]
    let bh0 = verify_rb_invariants(snap0)
    let sz0 = snap0.size()

    // Phase 3: Ordered range_fold queries across [1000, 9000]
    let range_h = tree.range_fold(1000, 9000, 0xcbf29ce484222325UL, fn(
      acc,
      k,
      v,
    ) {
      mix64(mix64(acc, k.to_uint64()), v.reinterpret_as_uint64())
    })
    let snap_range_h = snap0.range_fold(0, 16384, 0x12345678UL, fn(acc, k, v) {
      mix64(acc, k.to_uint64() ^ v.reinterpret_as_uint64())
    })

    digest = mix64(digest, range_h)
    digest = mix64(digest, snap_range_h)
    digest = mix64(digest, sz0.to_uint64())
    digest = mix64(digest, sz1.to_uint64())
    digest = mix64(digest, sz2.to_uint64())
    digest = mix64(digest, bh0.to_uint64())
    digest = mix64(digest, bh1.to_uint64())
    digest = mix64(digest, bh2.to_uint64())

    tel.write_int_le(sz1)
    tel.write_int_le(sz2)
    tel.write_int_le(bh2)
  }

  let bytes = tel.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    digest = mix64(digest, bytes[i].to_uint64())
  }
  digest
}
