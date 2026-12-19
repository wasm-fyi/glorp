///| Cyclic WasmGC Pickle Protocol 5 graph builder, verifier, and multi-memory digest
fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_bytes(h0 : UInt64, b : Bytes) -> UInt64 {
  let mut h = h0
  for i = 0; i < b.length(); i = i + 1 {
    h = (h ^ b[i].to_uint64()) * 1099511628211UL
  }
  h
}

fn make_oob_blob(seed : Int, len : Int) -> Bytes {
  let buf = Buffer(capacity=len)
  let mut s = (seed.to_uint64() + 1UL) * 0x9E3779B97F4A7C15UL
  for i = 0; i < len; i = i + 1 {
    s = s ^ (s << 13)
    s = s ^ (s >> 7)
    s = s ^ (s << 17)
    buf.write_byte(((s ^ i.to_uint64()) & 0xFFUL).to_byte())
  }
  buf.to_bytes()
}

fn digest_gc_graph(
  obj : PyObj,
  visited : Map[Int, Int],
  h0 : UInt64,
  cycle_cnt : Ref[Int],
) -> UInt64 {
  match visited.get(obj.id) {
    Some(order) => {
      cycle_cnt.val = cycle_cnt.val + 1
      return fnv_u64(h0, 0xC1C1E000UL | order.to_uint64())
    }
    None => ()
  }
  visited[obj.id] = visited.length()
  let mut h = h0
  match obj.kind {
    KNone => h = fnv_u64(h, 0x101UL)
    KBool(b) => h = fnv_u64(h, if b { 0x201UL } else { 0x200UL })
    KInt(v) => h = fnv_u64(h, v.reinterpret_as_uint64())
    KFloat(d) => h = fnv_u64(h, d.reinterpret_as_uint64())
    KStr(s) => {
      h = fnv_u64(h, 0x301UL)
      h = fnv_bytes(h, s)
    }
    KBytes(b) => {
      h = fnv_u64(h, 0x401UL)
      h = fnv_bytes(h, b)
    }
    KBuffer(bref) => {
      let oob_h = oob_digest(bref.oob_off, bref.oob_len)
      h = fnv_u64(h, oob_h)
      h = fnv_u64(h, if bref.is_ro { 1UL } else { 0UL })
      h = fnv_u64(h, bref.oob_len.to_uint64())
    }
    KTuple(items) => {
      h = fnv_u64(h, 0x500UL | items.length().to_uint64())
      for it in items {
        h = digest_gc_graph(it, visited, h, cycle_cnt)
      }
    }
    KList(items) => {
      h = fnv_u64(h, 0x600UL | items.length().to_uint64())
      for it in items {
        h = digest_gc_graph(it, visited, h, cycle_cnt)
      }
    }
    KDict(entries) => {
      h = fnv_u64(h, 0x700UL | entries.length().to_uint64())
      for e in entries {
        h = digest_gc_graph(e.0, visited, h, cycle_cnt)
        h = digest_gc_graph(e.1, visited, h, cycle_cnt)
      }
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  oob_reset()
  let mut acc = 14695981039346656037UL
  let mut next_id = 1

  fn nid() -> Int {
    let id = next_id
    next_id = next_id + 1
    id
  }

  for round = 0; round < 6; round = round + 1 {
    let shared_tag = mk_obj(nid(), KStr(b"proto5-tensor-shard"))
    let shared_meta = mk_obj(nid(), KTuple([
      mk_obj(nid(), KStr(b"fp16")),
      mk_obj(nid(), KInt(4096L + round.to_int64() * 128L)),
      mk_obj(nid(), KBool((round & 1) == 0)),
    ]))

    // Allocate two out-of-band PickleBuffers in Memory 1 ($oob_mem)
    let raw_ro = make_oob_blob(round * 2, 256 + round * 32)
    let off_ro = oob_store_buffer(raw_ro)
    if off_ro < 0 { return 0xDEAD0001UL }
    let buf_ro = mk_obj(nid(), KBuffer({
      oob_off: off_ro,
      oob_len: raw_ro.length(),
      is_ro: true,
      tag: round * 2,
    }))

    let raw_rw = make_oob_blob(round * 2 + 1, 192 + round * 16)
    let off_rw = oob_store_buffer(raw_rw)
    if off_rw < 0 { return 0xDEAD0002UL }
    let buf_rw = mk_obj(nid(), KBuffer({
      oob_off: off_rw,
      oob_len: raw_rw.length(),
      is_ro: false,
      tag: round * 2 + 1,
    }))

    // Cyclic list: cycle_list = [buf_ro, shared_tag, cycle_list]
    let cycle_list_arr : Array[PyObj] = []
    let cycle_list = mk_obj(nid(), KList(cycle_list_arr))
    cycle_list_arr.push(buf_ro)
    cycle_list_arr.push(shared_tag)
    cycle_list_arr.push(cycle_list) // Self-cycle!

    // Cyclic dict: root_dict["self"] = root_dict, root_dict["ring"] = cycle_list
    let root_entries : Array[(PyObj, PyObj)] = []
    let root_dict = mk_obj(nid(), KDict(root_entries))
    root_entries.push((mk_obj(nid(), KStr(b"tag")), shared_tag))
    root_entries.push((mk_obj(nid(), KStr(b"meta")), shared_meta))
    root_entries.push((mk_obj(nid(), KStr(b"weights")), buf_rw))
    root_entries.push((mk_obj(nid(), KStr(b"ring")), cycle_list))
    root_entries.push((mk_obj(nid(), KStr(b"big64")), mk_obj(nid(), KInt(0x123456789ABCDEF0L ^ round.to_int64()))))
    root_entries.push((mk_obj(nid(), KStr(b"scale")), mk_obj(nid(), KFloat(0.125 * (round + 1).to_double()))))
    root_entries.push((mk_obj(nid(), KStr(b"raw_bytes")), mk_obj(nid(), KBytes(b"\xCA\xFE\xBA\xBE\x05\x00"))))
    root_entries.push((mk_obj(nid(), KStr(b"empty")), mk_obj(nid(), KNone)))
    root_entries.push((mk_obj(nid(), KStr(b"self")), root_dict)) // Self-cycle!

    let enc = pickle_encode_proto5(root_dict)
    acc = fnv_u64(acc, enc.wire.length().to_uint64())
    acc = fnv_bytes(acc, enc.wire)

    let decoded = match pickle_decode_proto5(enc.wire, enc.oob_queue) {
      Some(obj) => obj
      None => return 0xDEAD0003UL
    }

    // Verify reconstructed cyclic WasmGC references
    let mut verified_cycles = 0
    match decoded.kind {
      KDict(entries) =>
        for e in entries {
          match e.0.kind {
            KStr(k) if k == b"self" =>
              if physical_equal(e.1, decoded) {
                verified_cycles = verified_cycles + 1
              }
            KStr(k) if k == b"ring" =>
              match e.1.kind {
                KList(arr) if arr.length() == 3 =>
                  if physical_equal(arr[2], e.1) {
                    verified_cycles = verified_cycles + 1
                  }
                _ => return 0xDEAD0004UL
              }
            _ => ()
          }
        }
      _ => return 0xDEAD0005UL
    }
    if verified_cycles != 2 {
      return 0xDEAD0006UL
    }

    let visited : Map[Int, Int] = Map::new()
    let cycle_cnt : Ref[Int] = { val: 0 }
    acc = digest_gc_graph(decoded, visited, acc, cycle_cnt)
    acc = fnv_u64(acc, cycle_cnt.val.to_uint64())
  }

  // Verify direct byte spot-check in Memory 1 ($oob_mem)
  acc = fnv_u64(acc, oob_verify_byte(0, 7).to_uint64())
  acc
}
