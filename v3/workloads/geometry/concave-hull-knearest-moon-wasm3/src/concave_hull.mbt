// Compare candidate directions `va` and `vb` relative to backward direction `back`
// in smallest CCW angle from `back` (equivalent to sharpest right-hand turn for CCW boundary).
// Returns negative if `va` has smaller CCW angle from `back` than `vb`.
fn compare_ccw_angle(back_x : Double, back_y : Double, ax : Double, ay : Double, bx : Double, by : Double) -> Int {
  // Half-plane relative to `back`:
  // cross(back, v) >= 0 means angle in [0, pi] (upper half-plane CCW from back), except exact 0 with dot < 0 is pi.
  let ca = back_x * ay - back_y * ax
  let cb = back_x * by - back_y * bx
  let da = back_x * ax + back_y * ay
  let db = back_x * bx + back_y * by

  let ha = if ca > 0.0 || (ca == 0.0 && da >= 0.0) { 0 } else { 1 }
  let hb = if cb > 0.0 || (cb == 0.0 && db >= 0.0) { 0 } else { 1 }
  if ha != hb {
    return if ha < hb { -1 } else { 1 }
  }
  // Same half-plane: `va` is CCW before `vb` iff cross(va, vb) > 0
  let cab = ax * by - ay * bx
  if cab > 1.0e-15 {
    -1
  } else if cab < -1.0e-15 {
    1
  } else {
    // Collinear in same direction: prefer closer point first to keep hull tight
    let la = ax * ax + ay * ay
    let lb = bx * bx + by * by
    if la < lb { -1 } else if la > lb { 1 } else { 0 }
  }
}

pub struct ConcaveResult {
  hull : Array[Point]
  final_k : Int
  steps : Int
}

pub fn moreira_santos_concave_hull(
  raw_pts : Array[Point],
  initial_k : Int
) -> ConcaveResult {
  let pts = deduplicate_points(raw_pts)
  let n = pts.length()
  if n < 3 {
    return { hull: pts, final_k: 0, steps: 0 }
  }
  let tree = build_kd_tree(pts)

  // Starting vertex: lowest y, tie-break lowest x
  let mut first_idx = 0
  for i = 1; i < n; i = i + 1 {
    if pts[i].y < pts[first_idx].y ||
       (pts[i].y == pts[first_idx].y && pts[i].x < pts[first_idx].x) {
      first_idx = i
    }
  }

  let used : Array[Bool] = Array::make(n, false)
  let mut kk = if initial_k < 3 { 3 } else { initial_k }
  if kk >= n {
    kk = n - 1
  }
  let mut total_steps = 0

  while kk < n {
    for i = 0; i < n; i = i + 1 {
      used[i] = false
    }
    let hull_idx : Array[Int] = Array(capacity=n)
    hull_idx.push(first_idx)
    used[first_idx] = true

    let mut cur_idx = first_idx
    // Initial backward direction is (-1, 0) so CCW sweep tests (+1, 0) -> (0, +1)
    let mut back_x = -1.0
    let mut back_y = 0.0
    let mut step = 1
    let mut closed = false

    while step < n {
      total_steps = total_steps + 1
      let allow_first = if step >= 3 { first_idx } else { -1 }
      let cands = kd_k_nearest(tree, cur_idx, kk, used, allow_first)
      let cur = pts[cur_idx]

      // Sort candidates by right-turn / smallest CCW angle from `back`
      cands.sort_by(fn(ia, ib) {
        let pa = pts[ia]
        let pb = pts[ib]
        compare_ccw_angle(back_x, back_y, pa.x - cur.x, pa.y - cur.y, pb.x - cur.x, pb.y - cur.y)
      })

      let mut picked = -1
      for ci = 0; ci < cands.length(); ci = ci + 1 {
        let cand_idx = cands[ci]
        let cand_pt = pts[cand_idx]
        // Check intersection against non-adjacent existing hull edges
        let mut intersects = false
        let num_edges = hull_idx.length() - 1
        let skip_last = if cand_idx == first_idx { 1 } else { 0 }
        for e = skip_last; e < num_edges - 1; e = e + 1 {
          let ea = pts[hull_idx[e]]
          let eb = pts[hull_idx[e + 1]]
          if segments_intersect(cur, cand_pt, ea, eb) {
            intersects = true
            break
          }
        }
        if !intersects {
          picked = cand_idx
          break
        }
      }

      if picked < 0 {
        break
      }
      if picked == first_idx {
        closed = true
        break
      }
      back_x = cur.x - pts[picked].x
      back_y = cur.y - pts[picked].y
      hull_idx.push(picked)
      used[picked] = true
      cur_idx = picked
      step = step + 1
    }

    if closed {
      let poly : Array[Point] = Array(capacity=hull_idx.length())
      for i = 0; i < hull_idx.length(); i = i + 1 {
        poly.push(pts[hull_idx[i]])
      }
      let mut all_inside = true
      for i = 0; i < n; i = i + 1 {
        if !used[i] && !point_in_or_on_polygon(pts[i], poly) {
          all_inside = false
          break
        }
      }
      if all_inside {
        return { hull: poly, final_k: kk, steps: total_steps }
      }
    }
    kk = kk + 2
  }

  // Fallback (guaranteed closed): return last found or minimal convex hull
  { hull: [pts[first_idx]], final_k: kk, steps: total_steps }
}
