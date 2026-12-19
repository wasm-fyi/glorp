///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn ascii_bytes(s : String) -> Bytes {
  let buf = @buffer.Buffer(size_hint=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    buf.write_byte(s[i].to_int().to_byte())
  }
  buf.to_bytes()
}

///|
fn hash_bytes(h : UInt64, b : Bytes) -> UInt64 {
  let mut acc = h
  for i = 0; i < b.length(); i = i + 1 {
    acc = fnv_mix(acc, b[i].to_int().to_uint64())
  }
  acc
}

///|
pub fn benchmark() -> UInt64 {
  bolt_reset()

  let key_index : @hashmap.HashMap[String, KeyIndex] = @hashmap.HashMap::new()
  let leases : Array[LeaseRecord] = [
    { id: 0x694d8d1a00001001L, ttl: 30L, granted_ttl: 30L, expiry_tick: 120L, keys: [] },
    { id: 0x694d8d1a00001002L, ttl: 60L, granted_ttl: 60L, expiry_tick: 240L, keys: [] },
    { id: 0x694d8d1a00001003L, ttl: 15L, granted_ttl: 15L, expiry_tick: 45L, keys: [] },
  ]

  let mut main_rev = 100L
  let kv_records : Array[(Revision, MvccKeyValue)] = []

  // Simulate 48 Kubernetes object writes + updates + deletes across 3 leases
  for step = 0; step < 48; step = step + 1 {
    let pod_id = step % 16
    let k = "/registry/pods/kube-system/coredns-" + pod_id.to_string()
    let ki = match key_index.get(k) {
      Some(existing) => existing
      None => {
        let created = KeyIndex::new(k)
        key_index.set(k, created)
        created
      }
    }

    main_rev = main_rev + 1L
    let sub_rev = (step % 3).to_int64()
    if step >= 36 && step % 5 == 0 {
      // Delete pod (tombstone revision)
      ki.tombstone(main_rev, sub_rev)
    } else {
      let (crev, ver) = ki.put(main_rev, sub_rev)
      let lease_idx = step % 3
      let lease = leases[lease_idx]
      lease.keys.push(k)
      let payload = "uid=etcd-v3;phase=Running;gen=" + ver.to_string() + ";rev=" + main_rev.to_string()
      let kv : MvccKeyValue = {
        key: ascii_bytes(k),
        create_revision: crev,
        mod_revision: main_rev,
        version: ver,
        value: ascii_bytes(payload),
        lease: lease.id,
      }
      kv_records.push((Revision::new(main_rev, sub_rev), kv))
    }
  }

  // Write MVCC revision->Protobuf entries into BoltDB slotted pages in auxiliary memory 1 ($bolt_pages)
  let pages : Array[BoltPageWriter] = []
  let mut cur_page = BoltPageWriter::new(0, 1L)
  let mut page_idx = 0

  for i = 0; i < kv_records.length(); i = i + 1 {
    let (rev, kv) = kv_records[i]
    let kbytes = rev.to_bolt_bytes()
    let vbytes = encode_mvcc_kv(kv)
    if !cur_page.append_entry(kbytes, vbytes) {
      pages.push(cur_page)
      page_idx = page_idx + 1
      cur_page = BoltPageWriter::new(page_idx, (page_idx + 1).to_int64())
      ignore(cur_page.append_entry(kbytes, vbytes))
    }
  }
  pages.push(cur_page)

  // Mirror page 0 to backup slot (page 32) inside $bolt_pages via multi-memory memory.copy
  bolt_copy_page(32 * 4096, 0, 4096)

  // Write lease expiry records into dedicated lease bucket bank (page 33)
  let lease_base = 33 * 4096
  let mut l_off = lease_base
  for i = 0; i < leases.length(); i = i + 1 {
    let lb = encode_lease_proto(leases[i])
    bolt_write_u32(l_off, lb.length())
    write_bytes_to_bolt(l_off + 4, lb)
    l_off = l_off + 4 + lb.length()
  }

  // Compact KeyIndex history up to revision (128, 0)
  let compact_at = Revision::new(128L, 0L)
  let mut total_pruned = 0
  for pod_id = 0; pod_id < 16; pod_id = pod_id + 1 {
    let k = "/registry/pods/kube-system/coredns-" + pod_id.to_string()
    match key_index.get(k) {
      Some(ki) => total_pruned = total_pruned + ki.compact(compact_at)
      None => ()
    }
  }

  // Typed-function-reference validator callback over decoded BoltDB pages
  let validator : (MvccKeyValue) -> UInt64 = fn(kv) {
    let mut h = 14695981039346656037UL
    h = hash_bytes(h, kv.key)
    h = hash_bytes(h, kv.value)
    h = fnv_mix(h, kv.create_revision.reinterpret_as_uint64())
    h = fnv_mix(h, kv.mod_revision.reinterpret_as_uint64())
    h = fnv_mix(h, kv.version.reinterpret_as_uint64())
    fnv_mix(h, kv.lease.reinterpret_as_uint64())
  }

  let mut digest = 14695981039346656037UL
  for p = 0; p < pages.length(); p = p + 1 {
    let (cnt, page_acc) = verify_bolt_page(p, validator)
    if cnt < 0 {
      return 0xBAD00001UL
    }
    digest = fnv_mix(digest, cnt.to_uint64())
    digest = fnv_mix(digest, page_acc)
    digest = fnv_mix(digest, bolt_hash_range(p * 4096, 4096).reinterpret_as_uint64())
  }

  // Verify mirrored backup page 32 hash equals page 0
  let p0_hash = bolt_hash_range(0, 4096).reinterpret_as_uint64()
  let p32_hash = bolt_hash_range(32 * 4096, 4096).reinterpret_as_uint64()
  if p0_hash != p32_hash {
    return 0xBAD00002UL
  }

  digest = fnv_mix(digest, bolt_hash_range(lease_base, l_off - lease_base).reinterpret_as_uint64())
  digest = fnv_mix(digest, total_pruned.to_uint64())
  digest
}
