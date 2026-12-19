// ============================================================================
// Larsson-Moffat Bucketed Frequency Priority Queue on WasmGC
// ============================================================================

let num_pq_buckets : Int = 64

priv struct BucketPQueue {
  buckets : Array[PairRecord?]
  mut max_bucket : Int
  mut active_pairs : Int
}

fn BucketPQueue::new() -> BucketPQueue {
  let buckets : Array[PairRecord?] = Array::make(num_pq_buckets, None)
  { buckets, max_bucket: -1, active_pairs: 0 }
}

fn count_to_bucket(count : Int) -> Int {
  let b = count - 2
  if b < 0 {
    -1
  } else if b >= num_pq_buckets - 1 {
    num_pq_buckets - 1
  } else {
    b
  }
}

fn BucketPQueue::unlink(self : BucketPQueue, rec : PairRecord) -> Unit {
  let b = rec.pq_bucket
  if b < 0 {
    return
  }
  match rec.pq_prev {
    Some(p) => p.pq_next = rec.pq_next
    None => self.buckets[b] = rec.pq_next
  }
  match rec.pq_next {
    Some(n) => n.pq_prev = rec.pq_prev
    None => ()
  }
  rec.pq_prev = None
  rec.pq_next = None
  rec.pq_bucket = -1
  self.active_pairs = self.active_pairs - 1
  if b == self.max_bucket {
    while self.max_bucket >= 0 {
      match self.buckets[self.max_bucket] {
        Some(_) => break
        None => self.max_bucket = self.max_bucket - 1
      }
    }
  }
}

fn BucketPQueue::update(self : BucketPQueue, rec : PairRecord) -> Unit {
  let target = count_to_bucket(rec.count)
  if target == rec.pq_bucket {
    return
  }
  if rec.pq_bucket >= 0 {
    self.unlink(rec)
  }
  if target >= 0 {
    let old_head = self.buckets[target]
    rec.pq_prev = None
    rec.pq_next = old_head
    match old_head {
      Some(h) => h.pq_prev = Some(rec)
      None => ()
    }
    self.buckets[target] = Some(rec)
    rec.pq_bucket = target
    self.active_pairs = self.active_pairs + 1
    if target > self.max_bucket {
      self.max_bucket = target
    }
  }
}

fn BucketPQueue::pop_max(self : BucketPQueue) -> PairRecord? {
  if self.max_bucket < 0 {
    return None
  }
  let b = self.max_bucket
  match self.buckets[b] {
    None => None
    Some(head) => {
      if b < num_pq_buckets - 1 {
        self.unlink(head)
        Some(head)
      } else {
        let mut best = head
        let mut cur = head.pq_next
        while true {
          match cur {
            None => break
            Some(node) => {
              if node.count > best.count {
                best = node
              }
              cur = node.pq_next
            }
          }
        }
        self.unlink(best)
        Some(best)
      }
    }
  }
}
