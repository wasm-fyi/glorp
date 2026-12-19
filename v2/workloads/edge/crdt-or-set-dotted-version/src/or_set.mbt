///|
/// Causal Add-Wins Observed-Remove Set (OR-Set) backed by a Dotted Version Vector
/// (DotContext) with zero tombstones.
pub struct CausalORSet {
  mut entries : @sorted_map.SortedMap[Int, Array[Dot]]
  ctx : DotContext
}

///|
pub fn CausalORSet::new() -> CausalORSet {
  { entries: @sorted_map.new(), ctx: DotContext::new() }
}

///|
pub fn CausalORSet::clone(self : CausalORSet) -> CausalORSet {
  let mut cloned = @sorted_map.new()
  self.entries.each(fn(elem, dots) {
    let arr : Array[Dot] = []
    for i = 0; i < dots.length(); i = i + 1 {
      arr.push(dots[i])
    }
    cloned = cloned.add(elem, arr)
  })
  { entries: cloned, ctx: self.ctx.clone() }
}

///|
fn dots_contain(dots : Array[Dot], target : Dot) -> Bool {
  for i = 0; i < dots.length(); i = i + 1 {
    if dots[i] == target {
      return true
    }
  }
  false
}

///|
fn sort_and_dedup_dots(dots : Array[Dot]) -> Array[Dot] {
  if dots.length() <= 1 {
    return dots
  }
  dots.sort()
  let out : Array[Dot] = []
  for i = 0; i < dots.length(); i = i + 1 {
    if i == 0 || dots[i] != dots[i - 1] {
      out.push(dots[i])
    }
  }
  out
}

///|
/// Add element at `replica`: allocates fresh causal dot and replaces any
/// previously observed dots for `elem` (exact DVV OR-Set add semantics).
pub fn CausalORSet::add(self : CausalORSet, replica : Int, elem : Int) -> CausalORSet {
  let d = self.ctx.next_dot(replica)
  self.entries = self.entries.add(elem, [d])
  let delta_entries = @sorted_map.new().add(elem, [d])
  let delta_ctx = DotContext::new()
  delta_ctx.add_dot(d)
  { entries: delta_entries, ctx: delta_ctx }
}

///|
/// Remove element: drops all currently observed dots for `elem` from `entries`
/// without creating tombstones (already-observed dots remain recorded in `ctx`).
pub fn CausalORSet::remove(self : CausalORSet, elem : Int) -> CausalORSet {
  let delta_ctx = DotContext::new()
  match self.entries.get(elem) {
    Some(dots) => {
      for i = 0; i < dots.length(); i = i + 1 {
        delta_ctx.add_dot(dots[i])
      }
      self.entries = self.entries.remove(elem)
    }
    None => ()
  }
  { entries: @sorted_map.new(), ctx: delta_ctx }
}

///|
pub fn CausalORSet::contains(self : CausalORSet, elem : Int) -> Bool {
  match self.entries.get(elem) {
    Some(dots) => not(dots.is_empty())
    None => false
  }
}

///|
pub fn CausalORSet::size(self : CausalORSet) -> Int {
  self.entries.length()
}

///|
/// Lattice join: keeps dots in (A ∩ B) ∪ (A \ ctx_B) ∪ (B \ ctx_A) and merges contexts.
pub fn CausalORSet::join(a : CausalORSet, b : CausalORSet) -> CausalORSet {
  let mut merged = @sorted_map.new()

  a.entries.each(fn(elem, dots_a) {
    let kept : Array[Dot] = []
    match b.entries.get(elem) {
      Some(dots_b) => {
        for i = 0; i < dots_a.length(); i = i + 1 {
          let d = dots_a[i]
          if dots_contain(dots_b, d) || not(b.ctx.contains(d)) {
            kept.push(d)
          }
        }
        for i = 0; i < dots_b.length(); i = i + 1 {
          let d = dots_b[i]
          if not(a.ctx.contains(d)) && not(dots_contain(kept, d)) {
            kept.push(d)
          }
        }
      }
      None => {
        for i = 0; i < dots_a.length(); i = i + 1 {
          let d = dots_a[i]
          if not(b.ctx.contains(d)) {
            kept.push(d)
          }
        }
      }
    }
    if not(kept.is_empty()) {
      merged = merged.add(elem, sort_and_dedup_dots(kept))
    }
  })

  b.entries.each(fn(elem, dots_b) {
    match a.entries.get(elem) {
      Some(_) => ()
      None => {
        let kept : Array[Dot] = []
        for i = 0; i < dots_b.length(); i = i + 1 {
          let d = dots_b[i]
          if not(a.ctx.contains(d)) {
            kept.push(d)
          }
        }
        if not(kept.is_empty()) {
          merged = merged.add(elem, sort_and_dedup_dots(kept))
        }
      }
    }
  })

  let joined_ctx = DotContext::join(a.ctx, b.ctx)
  { entries: merged, ctx: joined_ctx }
}

///|
pub fn CausalORSet::equals(self : CausalORSet, other : CausalORSet) -> Bool {
  if self.entries.length() != other.entries.length() {
    return false
  }
  if not(self.ctx.equals(other.ctx)) {
    return false
  }
  let mut same = true
  self.entries.each(fn(elem, dots) {
    match other.entries.get(elem) {
      Some(odots) => {
        if dots.length() != odots.length() {
          same = false
        } else {
          for i = 0; i < dots.length(); i = i + 1 {
            if dots[i] != odots[i] {
              same = false
            }
          }
        }
      }
      None => same = false
    }
  })
  same
}

///|
pub fn CausalORSet::encode(self : CausalORSet, buf : @buffer.Buffer) -> Unit {
  buf.write_int_le(self.entries.length())
  self.entries.each(fn(elem, dots) {
    buf.write_int_le(elem)
    buf.write_int_le(dots.length())
    for i = 0; i < dots.length(); i = i + 1 {
      buf.write_int_le(dots[i].replica)
      buf.write_int_le(dots[i].seq)
    }
  })
  self.ctx.encode(buf)
}
