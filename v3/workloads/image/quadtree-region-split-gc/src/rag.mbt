pub fn find_rep(reg : Region) -> Region {
  match reg.parent {
    None => reg
    Some(p) => {
      let root = find_rep(p)
      reg.parent = Some(root)
      root
    }
  }
}

fn edge_pair_key(a : Int, b : Int) -> UInt64 {
  let lo = if a < b { a } else { b }
  let hi = if a < b { b } else { a }
  (lo.to_uint64() << 32) | hi.to_uint64()
}

fn compute_merge_cost(a : Region, b : Region, boundary_len : Int) -> Int64 {
  let aa = a.area.to_int64()
  let ab = b.area.to_int64()
  if aa <= 0L || ab <= 0L {
    return 1_000_000_000L
  }
  let dr = a.sum_r * ab - b.sum_r * aa
  let dg = a.sum_g * ab - b.sum_g * aa
  let db = a.sum_b * ab - b.sum_b * aa
  // Ward merge cost scaled by 64 and lightly weighted by boundary contact
  let denom = aa * ab * (aa + ab)
  let dist_sq_num = dr * dr + dg * dg + db * db
  // Use floating-point safe scaling to avoid 64-bit overflow for large regions
  let scale = (aa.to_double() * ab.to_double()) / (aa + ab).to_double()
  let mr_a = a.sum_r.to_double() / aa.to_double()
  let mg_a = a.sum_g.to_double() / aa.to_double()
  let mb_a = a.sum_b.to_double() / aa.to_double()
  let mr_b = b.sum_r.to_double() / ab.to_double()
  let mg_b = b.sum_g.to_double() / ab.to_double()
  let mb_b = b.sum_b.to_double() / ab.to_double()
  let d2 = (mr_a - mr_b) * (mr_a - mr_b) +
    (mg_a - mg_b) * (mg_a - mg_b) +
    (mb_a - mb_b) * (mb_a - mb_b)
  ignore(denom)
  ignore(dist_sq_num)
  let b_bonus = if boundary_len > 1 { boundary_len.to_double() } else { 1.0 }
  let raw = (scale * d2) / (1.0 + 0.05 * b_bonus)
  raw.to_int64()
}

pub fn run_rag_merge(
  ctx : SplitContext,
  h : Int,
  cost_thresh : Int64,
  min_regions : Int,
) -> (Int, Int) {
  let w = ctx.w
  let edge_map : @hashmap.HashMap[UInt64, RagEdge] = @hashmap.HashMap([], capacity=1024)
  let pq : @priority_queue.PriorityQueue[RagEdge] = @priority_queue.PriorityQueue([])
  let mut next_seq = 0

  // Helper closure-free edge registration via horizontal + vertical sweeps
  let add_adj = fn(r1 : Region, r2 : Region) -> Unit {
    if r1.id == r2.id {
      return
    }
    let key = edge_pair_key(r1.id, r2.id)
    match edge_map.get(key) {
      Some(e) => e.boundary_len = e.boundary_len + 1
      None => {
        let e : RagEdge = {
          u: r1,
          v: r2,
          boundary_len: 1,
          cost: 0L,
          valid: true,
          seq_id: next_seq,
        }
        next_seq = next_seq + 1
        edge_map[key] = e
        r1.neighbors.push(e)
        r2.neighbors.push(e)
      }
    }
  }

  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let cur = match ctx.leaf_grid[y * w + x] {
        Some(r) => r
        None => continue
      }
      if x + 1 < w {
        match ctx.leaf_grid[y * w + (x + 1)] {
          Some(right) => add_adj(cur, right)
          None => ()
        }
      }
      if y + 1 < h {
        match ctx.leaf_grid[(y + 1) * w + x] {
          Some(down) => add_adj(cur, down)
          None => ()
        }
      }
    }
  }

  // Push initial edges with exact Ward merge cost
  for leaf in ctx.leaves {
    for e in leaf.neighbors {
      if e.u.id == leaf.id {
        let c = compute_merge_cost(e.u, e.v, e.boundary_len)
        let scored : RagEdge = {
          u: e.u,
          v: e.v,
          boundary_len: e.boundary_len,
          cost: c,
          valid: true,
          seq_id: next_seq,
        }
        next_seq = next_seq + 1
        e.valid = false
        edge_map[edge_pair_key(e.u.id, e.v.id)] = scored
        pq.push(scored)
      }
    }
  }

  let mut live_regions = ctx.leaves.length()
  let mut merges_done = 0

  while live_regions > min_regions {
    let e = match pq.pop() {
      None => break
      Some(top) => top
    }
    if !e.valid {
      continue
    }
    if e.cost > cost_thresh {
      break
    }
    let ru = find_rep(e.u)
    let rv = find_rep(e.v)
    if ru.id == rv.id || !ru.alive || !rv.alive {
      continue
    }

    // Merge smaller region into larger region
    let (keeper, absorbed) = if ru.area >= rv.area { (ru, rv) } else { (rv, ru) }
    keeper.area = keeper.area + absorbed.area
    keeper.sum_r = keeper.sum_r + absorbed.sum_r
    keeper.sum_g = keeper.sum_g + absorbed.sum_g
    keeper.sum_b = keeper.sum_b + absorbed.sum_b
    keeper.sum_sq = keeper.sum_sq + absorbed.sum_sq
    absorbed.parent = Some(keeper)
    absorbed.alive = false
    live_regions = live_regions - 1
    merges_done = merges_done + 1

    // Transfer neighbor edges from absorbed to keeper and recompute costs
    let seen_nbr : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([], capacity=16)
    for ne in keeper.neighbors {
      if !ne.valid {
        continue
      }
      let a = find_rep(ne.u)
      let b = find_rep(ne.v)
      if a.id == b.id {
        ne.valid = false
        continue
      }
      let other = if a.id == keeper.id { b } else { a }
      seen_nbr[other.id] = seen_nbr.get(other.id).unwrap_or(0) + ne.boundary_len
      ne.valid = false
    }
    for ne in absorbed.neighbors {
      if !ne.valid {
        continue
      }
      let a = find_rep(ne.u)
      let b = find_rep(ne.v)
      if a.id == b.id {
        ne.valid = false
        continue
      }
      let other = if a.id == keeper.id { b } else { a }
      seen_nbr[other.id] = seen_nbr.get(other.id).unwrap_or(0) + ne.boundary_len
      ne.valid = false
    }

    keeper.neighbors.clear()
    seen_nbr.each(fn(other_id, blen) {
      let other = find_rep(ctx.leaves[other_id])
      if other.id != keeper.id && other.alive {
        let new_cost = compute_merge_cost(keeper, other, blen)
        let fresh : RagEdge = {
          u: keeper,
          v: other,
          boundary_len: blen,
          cost: new_cost,
          valid: true,
          seq_id: next_seq,
        }
        next_seq = next_seq + 1
        keeper.neighbors.push(fresh)
        other.neighbors.push(fresh)
        pq.push(fresh)
      }
    })
  }
  (live_regions, merges_done)
}
