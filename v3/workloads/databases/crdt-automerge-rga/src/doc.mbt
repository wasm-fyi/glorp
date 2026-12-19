// ============================================================================
// Nested Automerge Document Model (LWW-Maps + RGA Text/List + PN-Counters)
// ============================================================================

priv struct LwwSlot {
  mut winner : OpId
  mut val : Val? // None = tombstone delete
}

priv struct MapObject {
  entries : @hashmap.HashMap[String, LwwSlot]
  keys : Array[String]
}

fn MapObject::new() -> MapObject {
  { entries: @hashmap.from_array([]), keys: [] }
}

fn MapObject::apply_lww(self : MapObject, key : String, id : OpId, v : Val?) -> Unit {
  match self.entries.get(key) {
    Some(slot) => {
      if opid_cmp(id, slot.winner) > 0 {
        slot.winner = id
        slot.val = v
      }
    }
    None => {
      self.entries.set(key, { winner: id, val: v })
      self.keys.push(key)
    }
  }
}

fn sort_strings(arr : Array[String]) -> Unit {
  for i = 1; i < arr.length(); i = i + 1 {
    let key = arr[i]
    let mut j = i - 1
    while j >= 0 && arr[j] > key {
      arr[j + 1] = arr[j]
      j = j - 1
    }
    arr[j + 1] = key
  }
}

priv struct DocState {
  maps : @hashmap.HashMap[UInt64, MapObject]
  seqs : @hashmap.HashMap[UInt64, RgaSeq]
  counters : @hashmap.HashMap[UInt64, Int64]
  applied_cnt_ops : @hashmap.HashMap[UInt64, Bool]
}

fn DocState::new() -> DocState {
  let maps : @hashmap.HashMap[UInt64, MapObject] = @hashmap.from_array([])
  maps.set(Root.pack(), MapObject::new())
  {
    maps,
    seqs: @hashmap.from_array([]),
    counters: @hashmap.from_array([]),
    applied_cnt_ops: @hashmap.from_array([]),
  }
}

fn DocState::ensure_map(self : DocState, obj : ObjId) -> MapObject {
  let k = obj.pack()
  match self.maps.get(k) {
    Some(m) => m
    None => {
      let m = MapObject::new()
      self.maps.set(k, m)
      m
    }
  }
}

fn DocState::ensure_seq(self : DocState, obj : ObjId) -> RgaSeq {
  let k = obj.pack()
  match self.seqs.get(k) {
    Some(s) => s
    None => {
      let s = RgaSeq::new()
      self.seqs.set(k, s)
      s
    }
  }
}

fn DocState::apply_op(self : DocState, op : CrdtOp) -> Unit {
  let child_obj = Obj(op.id)
  match op.kind {
    MakeMap(parent, key) => {
      ignore(self.ensure_map(child_obj))
      let pm = self.ensure_map(parent)
      pm.apply_lww(key, op.id, Some(VObj(child_obj)))
    }
    MakeText(parent, key) | MakeList(parent, key) => {
      ignore(self.ensure_seq(child_obj))
      let pm = self.ensure_map(parent)
      pm.apply_lww(key, op.id, Some(VObj(child_obj)))
    }
    MapPut(parent, key, v) => {
      let pm = self.ensure_map(parent)
      pm.apply_lww(key, op.id, Some(v))
    }
    MapDel(parent, key) => {
      let pm = self.ensure_map(parent)
      pm.apply_lww(key, op.id, None)
    }
    RgaInsert(seq_obj, after_id, v) => {
      let seq = self.ensure_seq(seq_obj)
      seq.insert(op.id, after_id, v)
    }
    RgaDelete(seq_obj, target_id) => {
      let seq = self.ensure_seq(seq_obj)
      seq.delete(target_id)
    }
    CounterInc(parent, key, delta) => {
      let opk = op.id.pack()
      if self.applied_cnt_ops.get(opk).unwrap_or(false) {
        return
      }
      self.applied_cnt_ops.set(opk, true)
      let ck = parent.pack() ^ hash_string(key)
      let cur = self.counters.get(ck).unwrap_or(0L)
      let next = cur + delta
      self.counters.set(ck, next)
      // Ensure map key tracks latest counter reference
      let pm = self.ensure_map(parent)
      if pm.entries.get(key) is None {
        pm.apply_lww(key, op.id, Some(VInt(0L)))
      }
    }
  }
}

fn DocState::hash_obj(self : DocState, obj : ObjId) -> UInt64 {
  let k = obj.pack()
  match self.maps.get(k) {
    Some(m) => {
      let sorted_keys : Array[String] = []
      for i = 0; i < m.keys.length(); i = i + 1 {
        sorted_keys.push(m.keys[i])
      }
      sort_strings(sorted_keys)
      let mut h = 0x4D41505F48415348UL
      for i = 0; i < sorted_keys.length(); i = i + 1 {
        let key = sorted_keys[i]
        h = fnv_mix(h, hash_string(key))
        let ck = k ^ hash_string(key)
        match self.counters.get(ck) {
          Some(cv) => {
            h = fnv_mix(h, 0xC007E7UL)
            h = fnv_mix(h, cv.reinterpret_as_uint64())
          }
          None => ()
        }
        match m.entries.get(key) {
          Some(slot) => {
            h = fnv_mix(h, slot.winner.pack())
            match slot.val {
              None => h = fnv_mix(h, 0xDEAD1000UL)
              Some(VObj(child)) => h = fnv_mix(h, self.hash_obj(child))
              Some(v) => h = fnv_mix(h, hash_val(v))
            }
          }
          None => ()
        }
      }
      h
    }
    None => {
      match self.seqs.get(k) {
        Some(seq) => seq.hash_seq()
        None => 0x55555555UL
      }
    }
  }
}

fn DocState::canonical_hash(self : DocState) -> UInt64 {
  self.hash_obj(Root)
}
