///|
/// Backwards-in-time Hudson coalescent-with-recombination simulator.
pub struct SimConfig {
  n_samples : Int
  genome_len : Int
  ne_base : Double
  recomb_rate : Double
  mut_rate : Double
  seed : UInt64
}

///|
fn xorshift64(rng : Ref[UInt64]) -> UInt64 {
  let mut x = rng.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  rng.val = x
  x
}

///|
fn next_uniform(rng : Ref[UInt64]) -> Double {
  let u = xorshift64(rng) >> 11
  (u.to_double() + 0.5) / 9007199254740992.0
}

///|
fn next_exp(rng : Ref[UInt64], rate : Double) -> Double {
  -@math.ln(next_uniform(rng)) / rate
}

///|
/// Coalesce two sorted segment chains `(a_head, b_head)` into a new parent node `parent_node`,
/// recording edges for segments transferred to `parent_node` and pruning MRCA intervals.
fn merge_two_chains(
  a_head : Segment?,
  b_head : Segment?,
  parent_node : Int,
  ts : TreeSequence,
  anc_map : AncestralMap,
) -> Segment? {
  let mut pa = a_head
  let mut pb = b_head
  let head_ref : Ref[Segment?] = { val: None }
  let tail_ref : Ref[Segment?] = { val: None }

  fn append_seg(
    head_ref : Ref[Segment?],
    tail_ref : Ref[Segment?],
    left : Int,
    right : Int,
    node : Int,
  ) -> Unit {
    if left >= right {
      return
    }
    match tail_ref.val {
      Some(t) => {
        if t.node == node && t.right == left {
          // Mutate? Segment.right is immutable, link new segment; edges already coalesced
          let s = Segment::new(left, right, node, None)
          t.next = Some(s)
          tail_ref.val = Some(s)
        } else {
          let s = Segment::new(left, right, node, None)
          t.next = Some(s)
          tail_ref.val = Some(s)
        }
      }
      None => {
        let s = Segment::new(left, right, node, None)
        head_ref.val = Some(s)
        tail_ref.val = Some(s)
      }
    }
  }



  while pa is Some(_) || pb is Some(_) {
    match (pa, pb) {
      (Some(a), None) => {
        append_seg(head_ref, tail_ref, a.left, a.right, a.node)
        pa = a.next
      }
      (None, Some(b)) => {
        append_seg(head_ref, tail_ref, b.left, b.right, b.node)
        pb = b.next
      }
      (Some(a), Some(b)) => {
        if a.right <= b.left {
          append_seg(head_ref, tail_ref, a.left, a.right, a.node)
          pa = a.next
        } else if b.right <= a.left {
          append_seg(head_ref, tail_ref, b.left, b.right, b.node)
          pb = b.next
        } else {
          // Overlapping region [ovl_l, ovl_r)
          if a.left < b.left {
            append_seg(head_ref, tail_ref, a.left, b.left, a.node)
          } else if b.left < a.left {
            append_seg(head_ref, tail_ref, b.left, a.left, b.node)
          }
          let ovl_l = if a.left > b.left { a.left } else { b.left }
          let ovl_r = if a.right < b.right { a.right } else { b.right }
          ts.add_edge(ovl_l, ovl_r, parent_node, a.node)
          ts.add_edge(ovl_l, ovl_r, parent_node, b.node)
          anc_map.decrement_interval(ovl_l, ovl_r)

          // Walk sub-intervals of [ovl_l, ovl_r) keeping only intervals with count > 1
          let mut cur_p = ovl_l
          while cur_p < ovl_r {
            let (end_p, cnt) = anc_map.next_interval_info(cur_p)
            let seg_r = if end_p < ovl_r { end_p } else { ovl_r }
            if cnt > 1 {
              append_seg(head_ref, tail_ref, cur_p, seg_r, parent_node)
            }
            cur_p = seg_r
          }

          // Advance consumed segments
          if a.right == ovl_r {
            pa = a.next
          } else {
            pa = Some(Segment::new(ovl_r, a.right, a.node, a.next))
          }
          if b.right == ovl_r {
            pb = b.next
          } else {
            pb = Some(Segment::new(ovl_r, b.right, b.node, b.next))
          }
        }
      }
      (None, None) => break
    }
  }
  head_ref.val
}

///|
/// Map active lineage position `pos` in a segment chain to exact genomic breakpoint
/// given offset `link_offset` within that lineage's [first_left, last_right) span.
fn resolve_breakpoint(head : Segment?, link_offset : Int) -> Int {
  match head {
    Some(first) => first.left + 1 + link_offset
    None => 1
  }
}

///|
/// Run Hudson coalescent-with-recombination with a typed demographic size callback `ne_at(t)`.
pub fn run_hudson_simulation(
  cfg : SimConfig,
  ne_at : (Double, Double) -> Double,
) -> TreeSequence {
  let ts = TreeSequence::new(cfg.genome_len, cfg.n_samples)
  let anc_map = AncestralMap::new(cfg.genome_len, cfg.n_samples)
  let max_lineages = 2048
  let lineages : FixedArray[Segment?] = FixedArray::make(max_lineages, None)
  let active_slots : Array[Int] = []
  let fenwick = FenwickTree::new(max_lineages)
  let rng : Ref[UInt64] = { val: cfg.seed }

  for i = 0; i < cfg.n_samples; i = i + 1 {
    let seg = Segment::new(0, cfg.genome_len, i, None)
    lineages[i] = Some(seg)
    active_slots.push(i)
    fenwick.set_value(i, segment_chain_links(Some(seg)))
  }

  let next_slot = cfg.n_samples
  let t = 0.0

  // Tail-recursive event step function
  fn sim_loop(
    t_cur : Double,
    next_slot_cur : Int,
  ) -> Unit {
    let k = active_slots.length()
    if k <= 1 {
      return
    }
    let ne = ne_at(cfg.ne_base, t_cur)
    let coal_rate = (k * (k - 1)).to_double() / (4.0 * ne)
    let total_links = fenwick.total_sum.to_double()
    let recomb_rate = total_links * cfg.recomb_rate
    let total_rate = coal_rate + recomb_rate
    if total_rate <= 0.0 {
      return
    }
    let dt = next_exp(rng, total_rate)
    let t_next = t_cur + dt

    let u = next_uniform(rng) * total_rate
    if u < coal_rate {
      // Coalescent event: pick two distinct active lineages uniformly
      let idx_a = (xorshift64(rng) % k.to_uint64()).to_int()
      let mut idx_b = (xorshift64(rng) % (k - 1).to_uint64()).to_int()
      if idx_b >= idx_a {
        idx_b = idx_b + 1
      }
      let slot_a = active_slots[idx_a]
      let slot_b = active_slots[idx_b]

      let parent_id = ts.add_internal_node(t_next)
      let merged = merge_two_chains(
        lineages[slot_a],
        lineages[slot_b],
        parent_id,
        ts,
        anc_map,
      )

      // Remove slot_b from active_slots (swap-remove)
      let last_idx = active_slots.length() - 1
      if idx_b != last_idx {
        active_slots[idx_b] = active_slots[last_idx]
      }
      ignore(active_slots.pop())
      lineages[slot_b] = None
      fenwick.set_value(slot_b, 0L)

      match merged {
        Some(_) => {
          lineages[slot_a] = merged
          fenwick.set_value(slot_a, segment_chain_links(merged))
        }
        None => {
          // Lineage completely reached MRCA across all segments; remove slot_a too
          let pos_a = if idx_a == last_idx { idx_b } else { idx_a }
          let new_last = active_slots.length() - 1
          if pos_a != new_last {
            active_slots[pos_a] = active_slots[new_last]
          }
          ignore(active_slots.pop())
          lineages[slot_a] = None
          fenwick.set_value(slot_a, 0L)
        }
      }
      sim_loop(t_next, next_slot_cur)
    } else {
      // Recombination event: sample weighted lineage & breakpoint from Fenwick tree
      let target_mass = (xorshift64(rng) % fenwick.total_sum.reinterpret_as_uint64()).reinterpret_as_int64()
      let (slot_x, prefix_before) = fenwick.find_cumulative(target_mass)
      let link_offset = (target_mass - prefix_before).to_int()
      let bp = resolve_breakpoint(lineages[slot_x], link_offset)
      let (left_c, right_c) = split_chain_at(lineages[slot_x], bp)
      match (left_c, right_c) {
        (Some(_), Some(_)) if next_slot_cur < max_lineages => {
          lineages[slot_x] = left_c
          fenwick.set_value(slot_x, segment_chain_links(left_c))
          lineages[next_slot_cur] = right_c
          fenwick.set_value(next_slot_cur, segment_chain_links(right_c))
          active_slots.push(next_slot_cur)
          sim_loop(t_next, next_slot_cur + 1)
        }
        _ => sim_loop(t_next, next_slot_cur)
      }
    }
  }

  sim_loop(t, next_slot)
  ignore(t)
  ts.sprinkle_mutations(cfg.mut_rate, rng, next_uniform)
  ts
}
