///| Event entry for PriorityQueue (min-heap simulated via reversed Compare)
priv struct SweepEvent {
  pt : RatPoint
  upper_seg : Segment? // Some(seg) if `pt` is the left/upper endpoint of `seg`
}

///| Reverse ordering so PriorityQueue (a max-heap) pops smallest (x, y) first
impl Compare for SweepEvent with compare(self : SweepEvent, other : SweepEvent) -> Int {
  let c = other.pt.cmp(self.pt)
  if c != 0 {
    return c
  }
  match (self.upper_seg, other.upper_seg) {
    (Some(a), Some(b)) => b.id.compare(a.id)
    (Some(_), None) => 1
    (None, Some(_)) => -1
    (None, None) => 0
  }
}

///|
impl Eq for SweepEvent with equal(self : SweepEvent, other : SweepEvent) -> Bool {
  self.pt == other.pt
}

///| Reported intersection record
pub struct IntersectionHit {
  pt : RatPoint
  seg_ids : Array[Int]
}

///| Push candidate intersection event if it lies strictly ahead of current sweep point `p`
fn check_and_push_event(
  s_left : Segment,
  s_right : Segment,
  cur_p : RatPoint,
  eq : @priority_queue.PriorityQueue[SweepEvent],
) -> Unit {
  match intersect_segments(s_left, s_right) {
    Some(ix) => {
      if ix > cur_p {
        eq.push({ pt: ix, upper_seg: None })
      }
    }
    None => ()
  }
}

///| Run exact Bentley-Ottmann O((n+k) log n) sweep-line intersection finder
pub fn find_intersections_bentley_ottmann(
  segments : Array[Segment],
) -> Array[IntersectionHit] {
  let eq : @priority_queue.PriorityQueue[SweepEvent] = @priority_queue.PriorityQueue::from_array([])
  for i = 0; i < segments.length(); i = i + 1 {
    let s = segments[i]
    let p_left : RatPoint = {
      x: Rat::new(@bigint.BigInt::from_int64(s.x1), @bigint.BigInt::from_int(1)),
      y: Rat::new(@bigint.BigInt::from_int64(s.y1), @bigint.BigInt::from_int(1)),
    }
    let p_right : RatPoint = {
      x: Rat::new(@bigint.BigInt::from_int64(s.x2), @bigint.BigInt::from_int(1)),
      y: Rat::new(@bigint.BigInt::from_int64(s.y2), @bigint.BigInt::from_int(1)),
    }
    eq.push({ pt: p_left, upper_seg: Some(s) })
    eq.push({ pt: p_right, upper_seg: None })
  }

  let mut status : StatusNode = Empty
  let hits : Array[IntersectionHit] = []

  while !eq.is_empty() {
    let first = match eq.pop() {
      Some(ev) => ev
      None => break
    }
    let p = first.pt
    let upper : Array[Segment] = []
    match first.upper_seg {
      Some(s) => upper.push(s)
      None => ()
    }

    // Drain all events sharing the exact same rational point `p`
    while !eq.is_empty() {
      match eq.peek() {
        Some(nxt) => {
          if nxt.pt == p {
            ignore(eq.pop())
            match nxt.upper_seg {
              Some(s) => upper.push(s)
              None => ()
            }
          } else {
            break
          }
        }
        None => break
      }
    }

    // 1. Collect L(p) and C(p) from sweep-status AVL tree
    let lower : Array[Segment] = []
    let interior : Array[Segment] = []
    avl_collect_through(status, p, lower, interior)

    let total_involved = upper.length() + lower.length() + interior.length()
    if total_involved >= 2 {
      let ids : Array[Int] = []
      for i = 0; i < upper.length(); i = i + 1 { ids.push(upper[i].id) }
      for i = 0; i < lower.length(); i = i + 1 { ids.push(lower[i].id) }
      for i = 0; i < interior.length(); i = i + 1 { ids.push(interior[i].id) }
      ids.sort()
      hits.push({ pt: p, seg_ids: ids })
    }

    // 2. Delete L(p) union C(p) using pre-event ordering
    for i = 0; i < lower.length(); i = i + 1 {
      status = avl_delete(status, lower[i], p.x, false)
    }
    for i = 0; i < interior.length(); i = i + 1 {
      status = avl_delete(status, interior[i], p.x, false)
    }

    // 3. Insert U(p) union C(p) using post-event ordering
    let active_at_p : Array[Segment] = []
    for i = 0; i < upper.length(); i = i + 1 {
      active_at_p.push(upper[i])
      status = avl_insert(status, upper[i], p.x, true)
    }
    for i = 0; i < interior.length(); i = i + 1 {
      active_at_p.push(interior[i])
      status = avl_insert(status, interior[i], p.x, true)
    }

    // 4. Find new adjacent pairs in status tree
    if active_at_p.length() == 0 {
      let (sl, sr) = avl_neighbors_of_point(status, p)
      match (sl, sr) {
        (Some(a), Some(b)) => check_and_push_event(a, b, p, eq)
        _ => ()
      }
    } else {
      // Find leftmost and rightmost segments among U(p) union C(p) in post-event order
      let mut s_leftmost = active_at_p[0]
      let mut s_rightmost = active_at_p[0]
      for i = 1; i < active_at_p.length(); i = i + 1 {
        let cur = active_at_p[i]
        if compare_active_segs(cur, s_leftmost, p.x, true) < 0 {
          s_leftmost = cur
        }
        if compare_active_segs(cur, s_rightmost, p.x, true) > 0 {
          s_rightmost = cur
        }
      }
      match avl_predecessor(status, s_leftmost, p.x, true) {
        Some(sl) => check_and_push_event(sl, s_leftmost, p, eq)
        None => ()
      }
      match avl_successor(status, s_rightmost, p.x, true) {
        Some(sr) => check_and_push_event(s_rightmost, sr, p, eq)
        None => ()
      }
    }
  }
  hits
}

///| Brute-force O(n^2) intersection counter (for verification on moderate subsets)
pub fn count_pair_intersections_bruteforce(segments : Array[Segment]) -> Int {
  let pts : Array[RatPoint] = []
  for i = 0; i < segments.length(); i = i + 1 {
    for j = i + 1; j < segments.length(); j = j + 1 {
      match intersect_segments(segments[i], segments[j]) {
        Some(p) => pts.push(p)
        None => ()
      }
    }
  }
  pts.sort()
  if pts.length() == 0 {
    return 0
  }
  let mut unique = 1
  for i = 1; i < pts.length(); i = i + 1 {
    if pts[i] != pts[i - 1] {
      unique = unique + 1
    }
  }
  unique
}
