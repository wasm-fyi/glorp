// Andrew's monotone chain on an arbitrary point slice [start, end)
pub fn monotone_chain_slice(
  pts : Array[Point],
  start : Int,
  end : Int
) -> Array[Point] {
  let len = end - start
  let slice : Array[Point] = Array::new(capacity=len)
  for i = start; i < end; i = i + 1 {
    slice.push(pts[i])
  }
  let uniq = sort_points_unique(slice)
  let n = uniq.length()
  if n <= 2 {
    return uniq
  }
  let lower : Array[Point] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    let p = uniq[i]
    while lower.length() >= 2 &&
          orient(lower[lower.length() - 2], lower[lower.length() - 1], p) <= 0.0 {
      ignore(lower.pop())
    }
    lower.push(p)
  }
  let upper : Array[Point] = Array::new(capacity=n)
  for i = n - 1; i >= 0; i = i - 1 {
    let p = uniq[i]
    while upper.length() >= 2 &&
          orient(upper[upper.length() - 2], upper[upper.length() - 1], p) <= 0.0 {
      ignore(upper.pop())
    }
    upper.push(p)
  }
  ignore(lower.pop())
  ignore(upper.pop())
  for i = 0; i < upper.length(); i = i + 1 {
    lower.push(upper[i])
  }
  lower
}

// Returns true iff candidate `b` is strictly better (further clockwise / more right-turn)
// than `a` as the next CCW hull vertex after `p`.
fn is_better_next(p : Point, a : Point, b : Point) -> Bool {
  if pt_eq(b, p) {
    return false
  }
  if pt_eq(a, p) {
    return true
  }
  let c = orient(p, a, b)
  if c < 0.0 {
    true
  } else if c > 0.0 {
    false
  } else {
    dist2(p, b) > dist2(p, a)
  }
}

// O(log m) binary tangent search on a CCW convex sub-hull `hull` from point `p`.
// Finds the vertex `hull[idx]` maximizing right-turn from `p` (Chan's Jarvis step).
pub fn tangent_binary_search(hull : Array[Point], p : Point) -> Point {
  let n = hull.length()
  if n <= 4 {
    let mut best = hull[0]
    for i = 1; i < n; i = i + 1 {
      if is_better_next(p, best, hull[i]) {
        best = hull[i]
      }
    }
    return best
  }

  let mut l = 0
  let mut r = n
  let mut up_l = is_better_next(p, hull[0], hull[1])
  if !up_l && !is_better_next(p, hull[0], hull[n - 1]) {
    return hull[0]
  }

  while r - l > 1 {
    let c = (l + r) / 2
    let up_c = is_better_next(p, hull[c], hull[(c + 1) % n])
    let down_c = is_better_next(p, hull[c], hull[(c - 1 + n) % n])
    if !up_c && !down_c {
      return hull[c]
    }
    if up_l {
      if !up_c || is_better_next(p, hull[c], hull[l]) {
        r = c
      } else {
        l = c
        up_l = up_c
      }
    } else {
      if up_c || is_better_next(p, hull[c], hull[l]) {
        l = c
        up_l = up_c
      } else {
        r = c
      }
    }
  }
  let cand_l = hull[l % n]
  let cand_r = hull[r % n]
  if is_better_next(p, cand_l, cand_r) {
    cand_r
  } else {
    cand_l
  }
}

pub struct ChanResult {
  hull : Array[Point]
  phases : Int
  subhulls_built : Int
}

// Chan's O(n log h) output-sensitive 2D convex hull algorithm.
// Starts at the lowest-y (then lowest-x) point and iterates m = min(n, 2^(2^t)).
pub fn chan_convex_hull(raw_pts : Array[Point]) -> ChanResult {
  let pts = sort_points_unique(raw_pts)
  let n = pts.length()
  if n <= 2 {
    return { hull: pts, phases: 0, subhulls_built: 0 }
  }

  // Starting vertex: lowest y, tie-break lowest x
  let mut start_pt = pts[0]
  for i = 1; i < n; i = i + 1 {
    let q = pts[i]
    if q.y < start_pt.y || (q.y == start_pt.y && q.x < start_pt.x) {
      start_pt = q
    }
  }

  let mut phases = 0
  let mut subhulls_built = 0
  let mut exp_t = 1
  while true {
    phases = phases + 1
    let m_raw = if exp_t >= 30 { n } else { 1 << exp_t }
    let m = if m_raw < n { m_raw } else { n }
    let k = (n + m - 1) / m

    // Phase 1: build k mini-hulls of size <= m
    let subhulls : Array[Array[Point]] = Array::new(capacity=k)
    for g = 0; g < k; g = g + 1 {
      let s = g * m
      let e = if s + m < n { s + m } else { n }
      subhulls.push(monotone_chain_slice(pts, s, e))
      subhulls_built = subhulls_built + 1
    }

    // Phase 2: Jarvis march up to m steps using O(log m) tangent binary search
    let hull : Array[Point] = Array::new(capacity=m + 1)
    hull.push(start_pt)
    let mut completed = false
    for _step = 0; _step < m; _step = _step + 1 {
      let cur = hull[hull.length() - 1]
      let mut best = cur
      for g = 0; g < k; g = g + 1 {
        let cand = tangent_binary_search(subhulls[g], cur)
        if is_better_next(cur, best, cand) {
          best = cand
        }
      }
      if pt_eq(best, start_pt) {
        completed = true
        break
      }
      hull.push(best)
    }

    if completed {
      return { hull, phases, subhulls_built }
    }
    if m >= n {
      return { hull, phases, subhulls_built }
    }
    exp_t = exp_t * 2
  }
  { hull: [], phases, subhulls_built }
}

// Normalize a CCW hull so it starts at lowest-y, lowest-x vertex for exact comparison
pub fn canonicalize_hull(hull : Array[Point]) -> Array[Point] {
  let k = hull.length()
  if k <= 1 {
    return hull.copy()
  }
  let mut idx = 0
  for i = 1; i < k; i = i + 1 {
    if hull[i].y < hull[idx].y ||
       (hull[i].y == hull[idx].y && hull[i].x < hull[idx].x) {
      idx = i
    }
  }
  let out : Array[Point] = Array::new(capacity=k)
  for i = 0; i < k; i = i + 1 {
    out.push(hull[(idx + i) % k])
  }
  out
}
