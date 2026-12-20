// ============================================================================
// Replicated Growable Array (RGA) Sequence Tree on WasmGC Heap References
// ============================================================================

priv struct RgaNode {
  id : OpId
  val : Val
  mut deleted : Bool
  mut next : RgaNode?
}

priv struct RgaSeq {
  mut head : RgaNode?
  by_id : @hashmap.HashMap[UInt64, RgaNode]
  mut total_nodes : Int
  mut tombstones : Int
}

fn RgaSeq::new() -> RgaSeq {
  { head: None, by_id: @hashmap.from_array([]), total_nodes: 0, tombstones: 0 }
}

// RGA insertion rule:
// Place new node immediately after `after_id` (or at list head if None),
// skipping over any already-present concurrent siblings whose OpId > new_id!
fn RgaSeq::insert(self : RgaSeq, id : OpId, after_id : OpId?, val : Val) -> Unit {
  if self.by_id.get(id.pack()) is Some(_) {
    return
  }
  let new_node : RgaNode = { id, val, deleted: false, next: None }
  self.by_id.set(id.pack(), new_node)
  self.total_nodes = self.total_nodes + 1

  let mut prev : RgaNode? = match after_id {
    None => None
    Some(aid) => self.by_id.get(aid.pack())
  }

  let mut cur : RgaNode? = match prev {
    None => self.head
    Some(p) => p.next
  }

  while cur is Some(cn) {
    if opid_cmp(cn.id, id) > 0 {
      prev = Some(cn)
      cur = cn.next
    } else {
      break
    }
  }

  new_node.next = cur
  match prev {
    None => self.head = Some(new_node)
    Some(p) => p.next = Some(new_node)
  }
}

fn RgaSeq::delete(self : RgaSeq, target_id : OpId) -> Unit {
  match self.by_id.get(target_id.pack()) {
    Some(n) => {
      if !n.deleted {
        n.deleted = true
        self.tombstones = self.tombstones + 1
      }
    }
    None => ()
  }
}

fn RgaSeq::visible_ids(self : RgaSeq) -> Array[OpId] {
  let out : Array[OpId] = []
  let mut cur = self.head
  while cur is Some(n) {
    if !n.deleted {
      out.push(n.id)
    }
    cur = n.next
  }
  out
}

fn RgaSeq::nth_visible_id(self : RgaSeq, pos : Int) -> OpId? {
  if pos < 0 {
    return None
  }
  let mut cur = self.head
  let mut idx = 0
  while cur is Some(n) {
    if !n.deleted {
      if idx == pos {
        return Some(n.id)
      }
      idx = idx + 1
    }
    cur = n.next
  }
  None
}

fn RgaSeq::visible_len(self : RgaSeq) -> Int {
  self.total_nodes - self.tombstones
}

fn RgaSeq::hash_seq(self : RgaSeq) -> UInt64 {
  let mut h = 14695981039346656037UL
  let mut cur = self.head
  let mut vis = 0
  while cur is Some(n) {
    if !n.deleted {
      h = fnv_mix(h, n.id.pack())
      h = fnv_mix(h, hash_val(n.val))
      vis = vis + 1
    }
    cur = n.next
  }
  h = fnv_mix(h, vis.to_uint64())
  h = fnv_mix(h, self.tombstones.to_uint64())
  h
}
