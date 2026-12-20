// Greiner-Hormann (1998) concave & self-intersecting polygon boolean clipper.

pub enum ClipOp {
  Intersection
  Union
  Difference
}

fn should_walk_forward(op : ClipOp, on_subject : Bool, is_entry : Bool) -> Bool {
  match op {
    Intersection => is_entry
    Union => !is_entry
    Difference => if on_subject { !is_entry } else { is_entry }
  }
}

// Deterministic general-position micro-perturbation to eliminate vertex-on-edge degeneracies
fn perturb_clip_poly(clip : Array[Pt2]) -> Array[Pt2] {
  let out : Array[Pt2] = []
  for i = 0; i < clip.length(); i = i + 1 {
    let fi = (i + 1).to_double()
    let dx = 1.37e-7 * ((fi * 1.6180339) % 1.0 - 0.5)
    let dy = 1.91e-7 * ((fi * 2.7182818) % 1.0 - 0.5)
    out.push({ x: clip[i].x + dx, y: clip[i].y + dy })
  }
  out
}

pub fn greiner_hormann_clip(
  subj : Array[Pt2],
  clip_raw : Array[Pt2],
  op : ClipOp,
) -> Array[Array[Pt2]] {
  let results : Array[Array[Pt2]] = []
  if subj.length() < 3 || clip_raw.length() < 3 {
    return results
  }
  let clip = perturb_clip_poly(clip_raw)

  let nodes : Array[GhNode] = []
  let subj_orig = alloc_ring(nodes, subj, true)
  let clip_orig = alloc_ring(nodes, clip, false)
  let ns = subj_orig.length()
  let nc = clip_orig.length()

  // Phase 1: Find all edge intersections and interleave into both circular rings
  let mut inter_count = 0
  for i = 0; i < ns; i = i + 1 {
    let sa = subj_orig[i]
    let sb = subj_orig[(i + 1) % ns]
    let ax = nodes[sa].x
    let ay = nodes[sa].y
    let bx = nodes[sb].x
    let by = nodes[sb].y

    for j = 0; j < nc; j = j + 1 {
      let ca = clip_orig[j]
      let cb = clip_orig[(j + 1) % nc]
      let (hit, ix, iy, ua, ub) = intersect_segments(
        ax,
        ay,
        bx,
        by,
        nodes[ca].x,
        nodes[ca].y,
        nodes[cb].x,
        nodes[cb].y,
      )
      if hit {
        let is_id = nodes.length()
        nodes.push({
          x: ix,
          y: iy,
          next: -1,
          prev: -1,
          neighbor: -1,
          alpha: ua,
          is_intersect: true,
          is_subj: true,
          entry: false,
          visited: false,
        })
        let ic_id = nodes.length()
        nodes.push({
          x: ix,
          y: iy,
          next: -1,
          prev: -1,
          neighbor: is_id,
          alpha: ub,
          is_intersect: true,
          is_subj: false,
          entry: false,
          visited: false,
        })
        nodes[is_id].neighbor = ic_id
        insert_sorted_alpha(nodes, sa, sb, is_id)
        insert_sorted_alpha(nodes, ca, cb, ic_id)
        inter_count = inter_count + 1
      }
    }
  }

  // Handle zero-intersection disjoint/nested cases
  if inter_count == 0 {
    let s_in_c = point_in_poly_even_odd(subj[0].x, subj[0].y, clip)
    let c_in_s = point_in_poly_even_odd(clip[0].x, clip[0].y, subj)
    match op {
      Intersection => {
        if s_in_c {
          results.push(subj)
        } else if c_in_s {
          results.push(clip)
        }
      }
      Union => {
        if s_in_c {
          results.push(clip)
        } else if c_in_s {
          results.push(subj)
        } else {
          results.push(subj)
          results.push(clip)
        }
      }
      Difference => {
        if s_in_c {
          ()
        } else if c_in_s {
          results.push(subj)
          let hole : Array[Pt2] = []
          let mut k = clip.length() - 1
          while k >= 0 {
            hole.push(clip[k])
            k = k - 1
          }
          results.push(hole)
        } else {
          results.push(subj)
        }
      }
    }
    return results
  }

  // Phase 2: Tag entry / exit flags around both rings
  let s_head = subj_orig[0]
  let mut s_status = !point_in_poly_even_odd(nodes[s_head].x, nodes[s_head].y, clip)
  let mut cur = nodes[s_head].next
  while cur != s_head {
    if nodes[cur].is_intersect {
      nodes[cur].entry = s_status
      s_status = !s_status
    }
    cur = nodes[cur].next
  }

  let c_head = clip_orig[0]
  let mut c_status = !point_in_poly_even_odd(nodes[c_head].x, nodes[c_head].y, subj)
  cur = nodes[c_head].next
  while cur != c_head {
    if nodes[cur].is_intersect {
      nodes[cur].entry = c_status
      c_status = !c_status
    }
    cur = nodes[cur].next
  }

  // Phase 3: Trace clipped contours across neighbor links
  // Only start at subject intersections whose initial walk direction is forward
  // so every outer contour is CCW (+area) and every hole contour is CW (-area).
  let total_nodes = nodes.length()
  let max_steps = total_nodes * 2 + 16
  for idx = 0; idx < total_nodes; idx = idx + 1 {
    if nodes[idx].is_intersect &&
      nodes[idx].is_subj &&
      !nodes[idx].visited &&
      should_walk_forward(op, true, nodes[idx].entry) {
      let contour : Array[Pt2] = []
      let start = idx
      let mut curr = start
      let mut on_subj = true
      let mut steps = 0

      while steps < max_steps {
        nodes[curr].visited = true
        let nb = nodes[curr].neighbor
        if nb >= 0 {
          nodes[nb].visited = true
        }
        contour.push({ x: nodes[curr].x, y: nodes[curr].y })
        let forward = should_walk_forward(op, on_subj, nodes[curr].entry)

        let mut next_node = if forward {
          nodes[curr].next
        } else {
          nodes[curr].prev
        }
        while !nodes[next_node].is_intersect && steps < max_steps {
          contour.push({ x: nodes[next_node].x, y: nodes[next_node].y })
          next_node = if forward {
            nodes[next_node].next
          } else {
            nodes[next_node].prev
          }
          steps = steps + 1
        }

        let hopped = nodes[next_node].neighbor
        if hopped < 0 || next_node == start || hopped == start {
          break
        }
        nodes[next_node].visited = true
        nodes[hopped].visited = true
        curr = hopped
        on_subj = !on_subj
        steps = steps + 1
      }

      if contour.length() >= 3 {
        results.push(contour)
      }
    }
  }

  results
}
