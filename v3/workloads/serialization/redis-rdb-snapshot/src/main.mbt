fn make_compressible_payload(seed : Int) -> Bytes {
  let buf = @buffer.new(size_hint=160)
  for i = 0; i < 160; i = i + 1 {
    let ch = 97 + ((i / 4 + seed) % 6)
    buf.write_byte(ch.to_byte())
  }
  buf.to_bytes()
}

fn make_key(prefix : Bytes, idx : Int) -> Bytes {
  let buf = @buffer.new(size_hint=prefix.length() + 4)
  buf.write_bytes(prefix)
  buf.write_bytes(int64_to_ascii_bytes(idx.to_int64()))
  buf.to_bytes()
}

pub fn benchmark() -> UInt64 {
  let db0_entries : Array[RdbEntry] = []
  let db1_entries : Array[RdbEntry] = []

  for i = 0; i < 16; i = i + 1 {
    let exp : UInt64? = if (i & 1) == 0 {
      Some(1734500000000UL + i.to_uint64() * 5000UL)
    } else {
      None
    }

    // String keys (integers + compressible LZF blobs)
    let str_val : Bytes = if (i % 3) == 0 {
      int64_to_ascii_bytes((i * 1337 - 500).to_int64())
    } else {
      make_compressible_payload(i)
    }
    db0_entries.push({ key: make_key(b"session:blob:", i), expire_ms: exp, val: Str(str_val) })

    // Hash Listpack entries
    let hash_pairs : Array[(Bytes, Bytes)] = [
      (b"user_id", int64_to_ascii_bytes((1000 + i).to_int64())),
      (b"tier", b"enterprise"),
      (b"balance_cents", int64_to_ascii_bytes((4200 + i * 25).to_int64())),
      (b"region", b"us-west-2"),
    ]
    db0_entries.push({
      key: make_key(b"account:meta:", i),
      expire_ms: None,
      val: HashListpack(hash_pairs),
    })

    // Sorted-set Listpack
    let z_lp : Array[(Bytes, Double)] = [
      (b"alpha", 12.5 + i.to_double()),
      (b"beta", 99.25 + i.to_double()),
      (b"gamma", 250.0 + i.to_double() * 2.0),
    ]
    db0_entries.push({
      key: make_key(b"rank:mini:", i),
      expire_ms: None,
      val: ZSetListpack(z_lp),
    })

    // Full ZSET_2 (double IEEE754 scores)
    let z_full : Array[(Bytes, Double)] = [
      (make_key(b"node:", i * 3 + 0), 100.125 + i.to_double()),
      (make_key(b"node:", i * 3 + 1), 200.625 + i.to_double()),
      (make_key(b"node:", i * 3 + 2), 300.875 + i.to_double()),
    ]
    db1_entries.push({
      key: make_key(b"leaderboard:", i),
      expire_ms: exp,
      val: ZSet2(z_full),
    })

    // IntSet
    let ints : Array[Int64] = [
      (i * 100 + 1).to_int64(),
      (i * 100 + 7).to_int64(),
      (i * 100 + 42).to_int64(),
      (i * 100 + 999999).to_int64(),
    ]
    db1_entries.push({
      key: make_key(b"shard:ids:", i),
      expire_ms: None,
      val: IntSet(ints),
    })
  }

  let dbs : Array[RdbDatabase] = [
    { db_index: 0, entries: db0_entries },
    { db_index: 1, entries: db1_entries },
  ]
  let rdb_bytes = serialize_rdb_v11(dbs)
  match decode_and_verify_rdb_v11(rdb_bytes) {
    Some(h) => (h ^ rdb_bytes.length().to_uint64()) * 1099511628211UL
    None => 0xDEAD0001UL
  }
}
