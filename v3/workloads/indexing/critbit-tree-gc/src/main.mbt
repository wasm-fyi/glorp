fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv1a_bytes(h : UInt64, b : Bytes) -> UInt64 {
  let mut acc = h
  let mut i = 0
  while i < b.length() {
    acc = (acc ^ b[i].to_int().to_uint64()) * 1099511628211UL
    i = i + 1
  }
  acc
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn push_ascii_dec(buf : @buffer.Buffer, val : Int, width : Int) -> Unit {
  let mut div = 1
  let mut w = 1
  while w < width {
    div = div * 10
    w = w + 1
  }
  let rem = val
  while div > 0 {
    let d = (rem / div) % 10
    buf.write_byte((48 + d).to_byte())
    div = div / 10
  }
}

fn push_ascii_hex(buf : @buffer.Buffer, val : UInt64, nibbles : Int) -> Unit {
  let mut s = (nibbles - 1) * 4
  while s >= 0 {
    let d = ((val >> s) & 0xFUL).to_int()
    let ch = if d < 10 { 48 + d } else { 87 + d }
    buf.write_byte(ch.to_byte())
    s = s - 4
  }
}

fn make_route_key(idx : Int, rng : UInt64) -> Bytes {
  let buf = @buffer.Buffer(size_hint=48)
  let kind = idx % 3
  if kind == 0 {
    buf.write_bytesview(b"/v3/svc-")
    push_ascii_dec(buf, (rng & 0x1FUL).to_int(), 2)
    buf.write_bytesview(b"/shard-")
    push_ascii_dec(buf, ((rng >> 5) & 0x0FUL).to_int(), 2)
    buf.write_bytesview(b"/doc-")
    push_ascii_dec(buf, idx, 4)
  } else if kind == 1 {
    buf.write_bytesview(b"org.wasmfyi.n")
    push_ascii_dec(buf, ((rng >> 10) & 0x1FUL).to_int(), 2)
    buf.write_bytesview(b".item-")
    push_ascii_hex(buf, rng >> 16, 6)
    buf.write_bytesview(b".k")
    push_ascii_dec(buf, idx, 4)
  } else {
    buf.write_bytesview(b"idx:")
    push_ascii_hex(buf, rng & 0xFFFFUL, 4)
    buf.write_bytesview(b":leaf-")
    push_ascii_dec(buf, idx, 4)
  }
  buf.to_bytes()
}

fn make_prefix_query(i : Int) -> Bytes {
  let buf = @buffer.Buffer(size_hint=24)
  let m = i % 3
  if m == 0 {
    buf.write_bytesview(b"/v3/svc-")
    push_ascii_dec(buf, i % 32, 2)
    buf.write_bytesview(b"/shard-")
    push_ascii_dec(buf, (i / 32) % 16, 2)
  } else if m == 1 {
    buf.write_bytesview(b"org.wasmfyi.n")
    push_ascii_dec(buf, i % 32, 2)
  } else {
    buf.write_bytesview(b"idx:")
    push_ascii_hex(buf, (i % 16).to_uint64(), 1)
  }
  buf.to_bytes()
}

pub fn benchmark() -> UInt64 {
  let tree = CritBitTree::new()
  let rng = Ref(0x2026_1218_CAFE_BABEUL)
  let keys : Array[Bytes] = []

  // 1. Insert 1,500 hierarchical keys + 150 value updates
  let mut i = 0
  while i < 1500 {
    let r = splitmix64(rng)
    let k = make_route_key(i, r)
    keys.push(k)
    ignore(tree.insert(k, i * 17 + 3))
    i = i + 1
  }
  let mut u = 0
  while u < 150 {
    let idx = (u * 9) % keys.length()
    ignore(tree.insert(keys[idx], idx * 31 + 99))
    u = u + 1
  }

  let mut digest = 14695981039346656037UL
  digest = fnv1a_u64(digest, tree.count.to_uint64())

  // 2. Verify positive and negative lookups
  let mut pos_hits = 0
  let mut pos_sum = 0UL
  let mut j = 0
  while j < keys.length() {
    match tree.lookup(keys[j]) {
      Some(v) => {
        pos_hits = pos_hits + 1
        pos_sum = pos_sum + v.to_uint64()
      }
      None => ()
    }
    j = j + 1
  }
  digest = fnv1a_u64(digest, pos_hits.to_uint64())
  digest = fnv1a_u64(digest, pos_sum)

  let mut neg_hits = 0
  let mut q = 0
  while q < 300 {
    let missing = make_route_key(5000 + q, splitmix64(rng))
    match tree.lookup(missing) {
      Some(_) => neg_hits = neg_hits + 1
      None => ()
    }
    q = q + 1
  }
  digest = fnv1a_u64(digest, neg_hits.to_uint64())

  // 3. Prefix scans (lexicographically ordered)
  let mut p = 0
  while p < 96 {
    let pfx = make_prefix_query(p)
    let matches = tree.all_prefixed(pfx)
    digest = fnv1a_u64(digest, matches.length().to_uint64())
    let mut m = 0
    while m < matches.length() {
      let (mk, mv) = matches[m]
      digest = fnv1a_bytes(digest, mk)
      digest = fnv1a_u64(digest, mv.to_uint64())
      m = m + 1
    }
    p = p + 1
  }

  // 4. Delete 360 keys and re-verify
  let mut del_ok = 0
  let mut d = 0
  while d < 360 {
    let idx = (d * 4 + 1) % keys.length()
    if tree.delete(keys[idx]) {
      del_ok = del_ok + 1
    }
    d = d + 1
  }
  digest = fnv1a_u64(digest, del_ok.to_uint64())
  digest = fnv1a_u64(digest, tree.count.to_uint64())

  // Re-insert 120 new keys and do final prefix check
  let mut n = 0
  while n < 120 {
    let k = make_route_key(2000 + n, splitmix64(rng))
    ignore(tree.insert(k, 8000 + n))
    n = n + 1
  }
  let tail = tree.all_prefixed(b"/v3/svc-00")
  digest = fnv1a_u64(digest, tree.count.to_uint64())
  digest = fnv1a_u64(digest, tail.length().to_uint64())
  digest
}
