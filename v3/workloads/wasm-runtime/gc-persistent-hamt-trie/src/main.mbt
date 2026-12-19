fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_str64(s : String) -> UInt64 {
  let mut h = 0xcbf29ce484222325UL
  for i = 0; i < s.length(); i = i + 1 {
    h = mix64(h, s[i].to_int().to_uint64())
  }
  h
}

fn make_key(id : Int, prefix : String) -> String {
  prefix + id.to_string()
}

pub fn benchmark() -> UInt64 {
  let mut digest = 0xcbf29ce484222325UL
  let tel = @buffer.new(size_hint=256)

  for round = 0; round < 2; round = round + 1 {
    let versions : Array[Hamt[Int64]] = Array::new(capacity=32)
    let ref_map : @hashmap.HashMap[String, Int64] = @hashmap.new(capacity=2048)

    let mut cur : Hamt[Int64] = Hamt::empty()
    let mut live_count = 0

    // Phase 1: Insert 1,800 keys across 18 persistent snapshots + collision keys
    for i = 0; i < 1800; i = i + 1 {
      let k = if i % 47 == 0 {
        make_key(i, "col_")
      } else {
        make_key(i * 17 + round * 7, "sym_")
      }
      let v = (i.to_int64() * 1315423911L) ^ (round.to_int64() * 0x517cc1b7L)
      let (next_trie, added) = cur.set(k, v)
      cur = next_trie
      if added {
        live_count = live_count + 1
      }
      ref_map.set(k, v)
      if i % 100 == 99 {
        versions.push(cur)
      }
    }

    // Phase 2: Persistent updates & deletions creating branched versions
    let mut branch_a = versions[versions.length() - 1]
    let mut branch_b = versions[versions.length() / 2]

    for i = 0; i < 600; i = i + 1 {
      let k = if i % 47 == 0 {
        make_key(i, "col_")
      } else {
        make_key(i * 17 + round * 7, "sym_")
      }
      if i % 3 == 0 {
        let (next_a, removed) = branch_a.remove(k)
        branch_a = next_a
        if removed {
          live_count = live_count - 1
        }
        ref_map.remove(k)
      } else {
        let nv = (i.to_int64() + 1L) * 99991L
        let (next_a, _) = branch_a.set(k, nv)
        branch_a = next_a
        ref_map.set(k, nv)
      }
    }

    for i = 1200; i < 1600; i = i + 1 {
      let k = make_key(i * 23 + round, "brB_")
      let (next_b, _) = branch_b.set(k, i.to_int64() * 777L)
      branch_b = next_b
    }

    // Verify branch_a matches ref_map 100%
    let (cnt_a, depth_a) = branch_a.stats(0)
    if cnt_a != live_count || cnt_a != ref_map.length() {
      abort("HAMT count mismatch vs HashMap")
    }
    ref_map.each(fn(k, expected_v) {
      match branch_a.get(k) {
        Some(actual_v) =>
          if actual_v != expected_v {
            abort("HAMT lookup value mismatch")
          }
        None => abort("HAMT missing key")
      }
    })

    // Verify historical snapshot immutability (versions[0] still has 100 keys!)
    let (cnt_v0, _) = versions[0].stats(0)
    if cnt_v0 != 100 {
      abort("Persistent snapshot mutated!")
    }

    // Phase 3: Persistent set algebra (union, intersect, diff) & algebraic size identity
    let u = branch_a.union_with(branch_b, fn(x, y) { x + y })
    let inter = branch_a.intersect_with(branch_b, fn(x, y) { x ^ y })
    let d = branch_a.diff(branch_b)

    let (cnt_b, depth_b) = branch_b.stats(0)
    let (cnt_u, _) = u.stats(0)
    let (cnt_i, _) = inter.stats(0)
    let (cnt_d, _) = d.stats(0)

    if cnt_u + cnt_i != cnt_a + cnt_b {
      abort("HAMT inclusion-exclusion identity failed")
    }
    if cnt_d != cnt_a - cnt_i {
      abort("HAMT diff identity failed")
    }

    let fold_sum = u.fold(0UL, fn(acc, k, v) {
      mix64(acc, hash_str64(k) ^ v.reinterpret_as_uint64())
    })
    digest = mix64(digest, fold_sum)
    digest = mix64(digest, cnt_a.to_uint64())
    digest = mix64(digest, depth_a.to_uint64())
    digest = mix64(digest, cnt_b.to_uint64())
    digest = mix64(digest, depth_b.to_uint64())
    digest = mix64(digest, cnt_u.to_uint64())
    digest = mix64(digest, cnt_i.to_uint64())
    digest = mix64(digest, cnt_d.to_uint64())

    tel.write_int_le(cnt_a)
    tel.write_int_le(cnt_u)
    tel.write_int_le(cnt_i)
  }

  let bytes = tel.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    digest = mix64(digest, bytes[i].to_uint64())
  }
  digest
}
