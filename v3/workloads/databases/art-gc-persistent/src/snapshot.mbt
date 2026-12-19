// ============================================================================
// MVCC Epoch Snapshot Store, Ordered Traversal, Range Scan & Node Telemetry
// ============================================================================

priv struct NodeStats {
  mut leaves : Int
  mut n4 : Int
  mut n16 : Int
  mut n48 : Int
  mut n256 : Int
  mut exact_slots : Int
}

fn NodeStats::new() -> NodeStats {
  { leaves: 0, n4: 0, n16: 0, n48: 0, n256: 0, exact_slots: 0 }
}

fn collect_stats(node : ArtNode, st : NodeStats) -> Unit {
  match node {
    Empty => ()
    Leaf(_) => st.leaves = st.leaves + 1
    N4(h, _, cs, len) => {
      st.n4 = st.n4 + 1
      if h.exact is Some(_) {
        st.exact_slots = st.exact_slots + 1
      }
      for i = 0; i < len; i = i + 1 {
        collect_stats(cs[i], st)
      }
    }
    N16(h, _, cs, len) => {
      st.n16 = st.n16 + 1
      if h.exact is Some(_) {
        st.exact_slots = st.exact_slots + 1
      }
      for i = 0; i < len; i = i + 1 {
        collect_stats(cs[i], st)
      }
    }
    N48(h, idx, cs, _) => {
      st.n48 = st.n48 + 1
      if h.exact is Some(_) {
        st.exact_slots = st.exact_slots + 1
      }
      for k = 0; k < 256; k = k + 1 {
        let s = idx[k]
        if s >= 0 {
          collect_stats(cs[s], st)
        }
      }
    }
    N256(h, cs, _) => {
      st.n256 = st.n256 + 1
      if h.exact is Some(_) {
        st.exact_slots = st.exact_slots + 1
      }
      for k = 0; k < 256; k = k + 1 {
        match cs[k] {
          Empty => ()
          c => collect_stats(c, st)
        }
      }
    }
  }
}

priv struct ScanAcc {
  mut hash : UInt64
  mut count : Int
  mut prev_key : FixedArray[Byte]?
  mut order_ok : Bool
}

fn ScanAcc::new() -> ScanAcc {
  { hash: 14695981039346656037UL, count: 0, prev_key: None, order_ok: true }
}

fn visit_leaf(lf : ArtLeaf, lo : FixedArray[Byte], hi : FixedArray[Byte], acc : ScanAcc) -> Unit {
  if bytes_cmp(lf.key, lo) >= 0 && bytes_cmp(lf.key, hi) <= 0 {
    match acc.prev_key {
      Some(pk) => {
        if bytes_cmp(pk, lf.key) >= 0 {
          acc.order_ok = false
        }
      }
      None => ()
    }
    acc.prev_key = Some(lf.key)
    acc.count = acc.count + 1
    acc.hash = fnv_mix(acc.hash, hash_bytes(lf.key))
    acc.hash = fnv_mix(acc.hash, lf.val)
    acc.hash = fnv_mix(acc.hash, lf.epoch.to_uint64())
  }
}

fn range_scan_rec(
  node : ArtNode,
  lo : FixedArray[Byte],
  hi : FixedArray[Byte],
  acc : ScanAcc,
) -> Unit {
  match node {
    Empty => ()
    Leaf(lf) => visit_leaf(lf, lo, hi, acc)
    N4(h, _, cs, len) => {
      if h.exact is Some(lf) {
        visit_leaf(lf, lo, hi, acc)
      }
      for i = 0; i < len; i = i + 1 {
        range_scan_rec(cs[i], lo, hi, acc)
      }
    }
    N16(h, _, cs, len) => {
      if h.exact is Some(lf) {
        visit_leaf(lf, lo, hi, acc)
      }
      for i = 0; i < len; i = i + 1 {
        range_scan_rec(cs[i], lo, hi, acc)
      }
    }
    N48(h, idx, cs, _) => {
      if h.exact is Some(lf) {
        visit_leaf(lf, lo, hi, acc)
      }
      for k = 0; k < 256; k = k + 1 {
        let s = idx[k]
        if s >= 0 {
          range_scan_rec(cs[s], lo, hi, acc)
        }
      }
    }
    N256(h, cs, _) => {
      if h.exact is Some(lf) {
        visit_leaf(lf, lo, hi, acc)
      }
      for k = 0; k < 256; k = k + 1 {
        match cs[k] {
          Empty => ()
          c => range_scan_rec(c, lo, hi, acc)
        }
      }
    }
  }
}

priv struct EpochManager {
  snapshots : Array[ArtNode]
  mut cur_root : ArtNode
  mut cur_epoch : Int
}

fn EpochManager::new() -> EpochManager {
  { snapshots: [Empty], cur_root: Empty, cur_epoch: 0 }
}

fn EpochManager::begin_epoch(self : EpochManager) -> Int {
  self.cur_epoch = self.cur_epoch + 1
  self.cur_epoch
}

fn EpochManager::put(self : EpochManager, key : FixedArray[Byte], val : UInt64) -> Bool {
  let (r2, ins) = art_insert(self.cur_root, key, val, self.cur_epoch, 0)
  self.cur_root = r2
  ins
}

fn EpochManager::del(self : EpochManager, key : FixedArray[Byte]) -> Bool {
  let (r2, deleted) = art_delete(self.cur_root, key, 0)
  self.cur_root = r2
  deleted
}

fn EpochManager::commit_snapshot(self : EpochManager) -> Int {
  self.snapshots.push(self.cur_root)
  self.snapshots.length() - 1
}

fn EpochManager::read_at(self : EpochManager, snap_id : Int, key : FixedArray[Byte]) -> ArtLeaf? {
  art_get(self.snapshots[snap_id], key, 0)
}
