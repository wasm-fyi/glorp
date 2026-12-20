// ============================================================================
// Causal Op-DAG, Lamport OpIDs & Automerge Operation Types on WasmGC
// ============================================================================

priv struct OpId {
  ctr : Int
  actor : Int
}

impl Eq for OpId with equal(self, other) {
  self.ctr == other.ctr && self.actor == other.actor
}

fn OpId::pack(self : OpId) -> UInt64 {
  (self.ctr.to_uint64() << 16) | (self.actor.to_uint64() & 0xFFFFUL)
}

fn opid_cmp(a : OpId, b : OpId) -> Int {
  if a.ctr < b.ctr {
    -1
  } else if a.ctr > b.ctr {
    1
  } else if a.actor < b.actor {
    -1
  } else if a.actor > b.actor {
    1
  } else {
    0
  }
}

priv enum ObjId {
  Root
  Obj(OpId)
}

fn ObjId::pack(self : ObjId) -> UInt64 {
  match self {
    Root => 0UL
    Obj(id) => id.pack() | (1UL << 63)
  }
}

priv enum Val {
  VNull
  VBool(Bool)
  VInt(Int64)
  VChar(Int) // Unicode code point for RGA text
  VStr(String)
  VObj(ObjId)
}

priv enum OpKind {
  MakeMap(ObjId, String)
  MakeText(ObjId, String)
  MakeList(ObjId, String)
  MapPut(ObjId, String, Val)
  MapDel(ObjId, String)
  RgaInsert(ObjId, OpId?, Val) // insert after Option[OpId] (None = head)
  RgaDelete(ObjId, OpId)       // tombstone target OpId
  CounterInc(ObjId, String, Int64)
}

priv struct CrdtOp {
  id : OpId
  deps : Array[OpId]
  kind : OpKind
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_string(s : String) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < s.length(); i = i + 1 {
    h = fnv_mix(h, s[i].to_int().to_uint64())
  }
  h
}

fn hash_val(v : Val) -> UInt64 {
  match v {
    VNull => 101UL
    VBool(b) => if b { 202UL } else { 203UL }
    VInt(x) => fnv_mix(303UL, x.reinterpret_as_uint64())
    VChar(c) => fnv_mix(404UL, c.to_uint64())
    VStr(s) => fnv_mix(505UL, hash_string(s))
    VObj(o) => fnv_mix(606UL, o.pack())
  }
}

priv struct CausalDag {
  ops : @hashmap.HashMap[UInt64, CrdtOp]
  applied : @hashmap.HashMap[UInt64, Bool]
  heads : Array[OpId]
  pending : Array[CrdtOp]
  mut max_ctr : Int
  mut buffered_out_of_order : Int
  mut duplicates_ignored : Int
}

fn CausalDag::new() -> CausalDag {
  {
    ops: @hashmap.from_array([]),
    applied: @hashmap.from_array([]),
    heads: [],
    pending: [],
    max_ctr: 0,
    buffered_out_of_order: 0,
    duplicates_ignored: 0,
  }
}

fn CausalDag::is_applied(self : CausalDag, id : OpId) -> Bool {
  self.applied.get(id.pack()).unwrap_or(false)
}

fn CausalDag::deps_satisfied(self : CausalDag, op : CrdtOp) -> Bool {
  for i = 0; i < op.deps.length(); i = i + 1 {
    if !self.is_applied(op.deps[i]) {
      return false
    }
  }
  match op.kind {
    RgaInsert(_, Some(after_id), _) => {
      if !self.is_applied(after_id) {
        return false
      }
    }
    RgaDelete(_, target_id) => {
      if !self.is_applied(target_id) {
        return false
      }
    }
    _ => ()
  }
  true
}

fn CausalDag::update_heads(self : CausalDag, op : CrdtOp) -> Unit {
  // Remove any head superseded by op.deps
  let next_heads : Array[OpId] = []
  for i = 0; i < self.heads.length(); i = i + 1 {
    let h = self.heads[i]
    let mut covered = false
    for j = 0; j < op.deps.length(); j = j + 1 {
      if op.deps[j] == h {
        covered = true
        break
      }
    }
    if !covered {
      next_heads.push(h)
    }
  }
  next_heads.push(op.id)
  self.heads.clear()
  for i = 0; i < next_heads.length(); i = i + 1 {
    self.heads.push(next_heads[i])
  }
}

fn CausalDag::enqueue_and_drain(self : CausalDag, op : CrdtOp) -> Array[CrdtOp] {
  if self.is_applied(op.id) {
    self.duplicates_ignored = self.duplicates_ignored + 1
    return []
  }

  // Avoid duplicate entries in pending buffer
  for i = 0; i < self.pending.length(); i = i + 1 {
    if self.pending[i].id == op.id {
      self.duplicates_ignored = self.duplicates_ignored + 1
      return []
    }
  }

  let ready : Array[CrdtOp] = []
  if !self.deps_satisfied(op) {
    self.pending.push(op)
    self.buffered_out_of_order = self.buffered_out_of_order + 1
    return ready
  }

  let q : @deque.Deque[CrdtOp] = @deque.from_array([op])
  while q.length() > 0 {
    match q.pop_front() {
      None => break
      Some(cur) => {
        let k = cur.id.pack()
        if self.applied.get(k).unwrap_or(false) {
          continue
        }
        self.applied.set(k, true)
        self.ops.set(k, cur)
        if cur.id.ctr > self.max_ctr {
          self.max_ctr = cur.id.ctr
        }
        self.update_heads(cur)
        ready.push(cur)

        // Check if any pending ops are now causally unblocked
        let mut idx = 0
        while idx < self.pending.length() {
          let p = self.pending[idx]
          if self.deps_satisfied(p) {
            let last = self.pending.pop()
            match last {
              Some(tail) => {
                if idx < self.pending.length() {
                  self.pending[idx] = tail
                }
              }
              None => ()
            }
            q.push_back(p)
          } else {
            idx = idx + 1
          }
        }
      }
    }
  }
  ready
}
