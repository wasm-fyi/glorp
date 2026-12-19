#derive(Eq)
pub enum WAClipOp {
  Intersection
  Union
  Difference
}

pub struct WANode {
  id : Int
  pt : Pt2
  is_isect : Bool
  alpha : Double
  entering : Bool
  mut visited : Bool
  mut next : WANode?
  mut prev : WANode?
  mut neighbor : WANode?
}

fn wa_next(n : WANode) -> WANode {
  match n.next {
    Some(x) => x
    None => n
  }
}

fn wa_prev(n : WANode) -> WANode {
  match n.prev {
    Some(x) => x
    None => n
  }
}

struct PendingIsect {
  edge_idx : Int
  node : WANode
}

fn build_ring_nodes(
  ring : Array[Pt2],
  next_id : Ref[Int],
) -> Array[WANode] {
  let n = ring.length()
  let base : Array[WANode] = []
  for i = 0; i < n; i = i + 1 {
    let nd : WANode = {
      id: next_id.val,
      pt: ring[i],
      is_isect: false,
      alpha: 0.0,
      entering: false,
      visited: false,
      next: None,
      prev: None,
      neighbor: None,
    }
    next_id.val += 1
    base.push(nd)
  }
  for i = 0; i < n; i = i + 1 {
    base[i].next = Some(base[(i + 1) % n])
    base[i].prev = Some(base[(i + n - 1) % n])
  }
  base
}

fn splice_intersections_into_ring(
  base : Array[WANode],
  isects : Array[PendingIsect],
) -> Array[WANode] {
  let n = base.length()
  let by_edge : Array[Array[WANode]] = []
  for _i = 0; _i < n; _i = _i + 1 {
    by_edge.push([])
  }
  for i = 0; i < isects.length(); i = i + 1 {
    by_edge[isects[i].edge_idx].push(isects[i].node)
  }
  let all_nodes : Array[WANode] = []
  for i = 0; i < n; i = i + 1 {
    let start = base[i]
    let end = base[(i + 1) % n]
    all_nodes.push(start)
    let edge_list = by_edge[i]
    if edge_list.length() > 0 {
      edge_list.sort_by(fn(a, b) {
        if a.alpha < b.alpha {
          -1
        } else if a.alpha > b.alpha {
          1
        } else {
          0
        }
      })
      let mut prev_nd = start
      for k = 0; k < edge_list.length(); k = k + 1 {
        let cur = edge_list[k]
        prev_nd.next = Some(cur)
        cur.prev = Some(prev_nd)
        all_nodes.push(cur)
        prev_nd = cur
      }
      prev_nd.next = Some(end)
      end.prev = Some(prev_nd)
    }
  }
  all_nodes
}

pub fn weiler_atherton_clip(
  subj_rings_in : Array[Array[Pt2]],
  clip_rings_in : Array[Array[Pt2]],
  op : WAClipOp,
) -> Array[Array[Pt2]] {
  // Normalize outer (index 0) CCW, holes (index >= 1) CW
  let subj_rings : Array[Array[Pt2]] = []
  for i = 0; i < subj_rings_in.length(); i = i + 1 {
    subj_rings.push(ensure_orientation(subj_rings_in[i], i == 0))
  }
  let clip_rings : Array[Array[Pt2]] = []
  for i = 0; i < clip_rings_in.length(); i = i + 1 {
    clip_rings.push(ensure_orientation(clip_rings_in[i], i == 0))
  }

  let next_id : Ref[Int] = { val: 0 }
  let subj_bases : Array[Array[WANode]] = []
  let subj_isects : Array[Array[PendingIsect]] = []
  for r = 0; r < subj_rings.length(); r = r + 1 {
    subj_bases.push(build_ring_nodes(subj_rings[r], next_id))
    subj_isects.push([])
  }
  let clip_bases : Array[Array[WANode]] = []
  let clip_isects : Array[Array[PendingIsect]] = []
  for r = 0; r < clip_rings.length(); r = r + 1 {
    clip_bases.push(build_ring_nodes(clip_rings[r], next_id))
    clip_isects.push([])
  }

  // Compute all subject x clipper crossings across all outer + island rings
  for sr = 0; sr < subj_rings.length(); sr = sr + 1 {
    let sring = subj_rings[sr]
    let sn = sring.length()
    for si = 0; si < sn; si = si + 1 {
      let sa = sring[si]
      let sb = sring[(si + 1) % sn]
      for cr = 0; cr < clip_rings.length(); cr = cr + 1 {
        let cring = clip_rings[cr]
        let cn = cring.length()
        for ci = 0; ci < cn; ci = ci + 1 {
          let ca = cring[ci]
          let cb = cring[(ci + 1) % cn]
          match segment_intersect(sa, sb, ca, cb) {
            Some((ipt, ts, tc, entering)) => {
              let s_nd : WANode = {
                id: next_id.val,
                pt: ipt,
                is_isect: true,
                alpha: ts,
                entering,
                visited: false,
                next: None,
                prev: None,
                neighbor: None,
              }
              next_id.val += 1
              let c_nd : WANode = {
                id: next_id.val,
                pt: ipt,
                is_isect: true,
                alpha: tc,
                entering: !entering,
                visited: false,
                next: None,
                prev: None,
                neighbor: Some(s_nd),
              }
              next_id.val += 1
              s_nd.neighbor = Some(c_nd)
              subj_isects[sr].push({ edge_idx: si, node: s_nd })
              clip_isects[cr].push({ edge_idx: ci, node: c_nd })
            }
            None => ()
          }
        }
      }
    }
  }

  let all_subj_nodes : Array[Array[WANode]] = []
  for sr = 0; sr < subj_rings.length(); sr = sr + 1 {
    all_subj_nodes.push(
      splice_intersections_into_ring(subj_bases[sr], subj_isects[sr]),
    )
  }
  let all_clip_nodes : Array[Array[WANode]] = []
  for cr = 0; cr < clip_rings.length(); cr = cr + 1 {
    all_clip_nodes.push(
      splice_intersections_into_ring(clip_bases[cr], clip_isects[cr]),
    )
  }

  let out_rings : Array[Array[Pt2]] = []

  // Trace crossing cycles
  let want_entering_start = op == Intersection
  for sr = 0; sr < all_subj_nodes.length(); sr = sr + 1 {
    let nodes = all_subj_nodes[sr]
    for i = 0; i < nodes.length(); i = i + 1 {
      let start = nodes[i]
      if !start.is_isect || start.visited ||
        start.entering != want_entering_start {
        continue
      }
      let loop_pts : Array[Pt2] = []
      let mut cur = start
      let mut on_subj = true
      let mut guard_cnt = 0
      while guard_cnt < 10000 {
        guard_cnt += 1
        cur.visited = true
        match cur.neighbor {
          Some(nb) => nb.visited = true
          None => ()
        }
        loop_pts.push(cur.pt)
        if on_subj {
          cur = wa_next(cur)
          while !cur.is_isect && cur.id != start.id {
            loop_pts.push(cur.pt)
            cur = wa_next(cur)
          }
        } else {
          let step_back = op == Difference
          cur = if step_back { wa_prev(cur) } else { wa_next(cur) }
          while !cur.is_isect && cur.id != start.id {
            loop_pts.push(cur.pt)
            cur = if step_back { wa_prev(cur) } else { wa_next(cur) }
          }
        }
        if cur.id == start.id {
          break
        }
        match cur.neighbor {
          Some(nb) => {
            if nb.id == start.id {
              break
            }
            cur = nb
            on_subj = !on_subj
          }
          None => break
        }
      }
      if loop_pts.length() >= 3 && signed_area(loop_pts).abs() > 1.0e-7 {
        out_rings.push(loop_pts)
      }
    }
  }

  // Handle non-intersecting rings (completely inside/outside or uncrossed islands)
  for sr = 0; sr < subj_rings.length(); sr = sr + 1 {
    if subj_isects[sr].length() == 0 {
      let inside_clip = point_in_poly_with_holes(subj_rings[sr][0], clip_rings)
      let keep = match op {
        Intersection => inside_clip
        Union => !inside_clip
        Difference => !inside_clip
      }
      if keep {
        out_rings.push(subj_rings[sr].copy())
      }
    }
  }
  for cr = 0; cr < clip_rings.length(); cr = cr + 1 {
    if clip_isects[cr].length() == 0 {
      let inside_subj = point_in_poly_with_holes(clip_rings[cr][0], subj_rings)
      match op {
        Intersection => if inside_subj { out_rings.push(clip_rings[cr].copy()) }
        Union => if !inside_subj { out_rings.push(clip_rings[cr].copy()) }
        Difference =>
          if inside_subj {
            // Reversed hole cut out of subject
            let rev = clip_rings[cr].copy()
            rev.rev_in_place()
            out_rings.push(rev)
          }
      }
    }
  }

  out_rings
}
