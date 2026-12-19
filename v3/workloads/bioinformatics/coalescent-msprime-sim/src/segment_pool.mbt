///|
/// WasmGC Segment linked lists and ancestral overlap map for Hudson ARG simulation.
pub struct Segment {
  left : Int
  right : Int
  node : Int
  mut next : Segment?
}

///|
pub fn Segment::new(
  left : Int,
  right : Int,
  node : Int,
  next : Segment?,
) -> Segment {
  { left, right, node, next }
}

///|
/// Computes total recombination links spanned by a lineage's segment chain:
/// each unit interval between `first_left` and `last_right - 1` is a valid breakpoint
/// (Hudson trapped-nonancestral links included, matching msprime's standard link model).
pub fn segment_chain_links(head : Segment?) -> Int64 {
  match head {
    None => 0L
    Some(first) => {
      let mut cur = first
      while true {
        match cur.next {
          Some(nxt) => cur = nxt
          None => break
        }
      }
      let span = cur.right - first.left - 1
      if span > 0 {
        span.to_int64()
      } else {
        0L
      }
    }
  }
}

///|
/// Tail-recursive helper to split a segment chain at genomic coordinate `bp`,
/// returning (left_tail_updated, right_head).
pub fn split_chain_at(head : Segment?, bp : Int) -> (Segment?, Segment?) {
  match head {
    None => (None, None)
    Some(seg) => {
      if seg.right <= bp {
        let (l_rest, r_head) = split_chain_at(seg.next, bp)
        seg.next = l_rest
        (Some(seg), r_head)
      } else if seg.left < bp {
        let right_part = Segment::new(bp, seg.right, seg.node, seg.next)
        let left_part = Segment::new(seg.left, bp, seg.node, None)
        (Some(left_part), Some(right_part))
      } else {
        (None, Some(seg))
      }
    }
  }
}

///|
/// Sorted piecewise-constant ancestral sample count map over [0, L).
/// Used to detect intervals where ancestral count drops to 1 (MRCA reached!).
pub struct AncestralMap {
  coords : Array[Int]
  counts : Array[Int]
}

///|
pub fn AncestralMap::new(genome_len : Int, n_samples : Int) -> AncestralMap {
  { coords: [0, genome_len], counts: [n_samples, 0] }
}

///|
fn AncestralMap::find_idx(self : AncestralMap, pos : Int) -> Int {
  let mut lo = 0
  let mut hi = self.coords.length() - 1
  while lo < hi {
    let mid = (lo + hi + 1) >> 1
    if self.coords[mid] <= pos {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  lo
}

///|
fn AncestralMap::ensure_breakpoint(self : AncestralMap, pos : Int) -> Int {
  let idx = self.find_idx(pos)
  if self.coords[idx] == pos {
    return idx
  }
  let c = self.counts[idx]
  self.coords.insert(idx + 1, pos)
  self.counts.insert(idx + 1, c)
  idx + 1
}

///|
pub fn AncestralMap::decrement_interval(
  self : AncestralMap,
  left : Int,
  right : Int,
) -> Unit {
  if left >= right {
    return
  }
  let i0 = self.ensure_breakpoint(left)
  let i1 = self.ensure_breakpoint(right)
  for i = i0; i < i1; i = i + 1 {
    self.counts[i] = self.counts[i] - 1
  }
}

///|
/// Returns the next breakpoint >= `pos` where ancestral count == 1 or != current_is_mrca.
pub fn AncestralMap::next_interval_info(
  self : AncestralMap,
  pos : Int,
) -> (Int, Int) {
  let idx = self.find_idx(pos)
  let end_pos = if idx + 1 < self.coords.length() {
    self.coords[idx + 1]
  } else {
    pos
  }
  (end_pos, self.counts[idx])
}
