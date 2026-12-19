///| GC-allocated balanced AVL tree for active sweep-line status segments
pub enum StatusNode {
  Empty
  Node(Segment, Int, StatusNode, StatusNode) // (segment, height, left, right)
}

///|
fn height(n : StatusNode) -> Int {
  match n {
    Empty => 0
    Node(_, h, _, _) => h
  }
}

///|
fn make_node(s : Segment, l : StatusNode, r : StatusNode) -> StatusNode {
  let hl = height(l)
  let hr = height(r)
  let h = 1 + (if hl > hr { hl } else { hr })
  Node(s, h, l, r)
}

///|
fn rotate_right(y : StatusNode) -> StatusNode {
  match y {
    Node(sy, _, Node(sx, _, t1, t2), t3) => {
      make_node(sx, t1, make_node(sy, t2, t3))
    }
    _ => y
  }
}

///|
fn rotate_left(x : StatusNode) -> StatusNode {
  match x {
    Node(sx, _, t1, Node(sy, _, t2, t3)) => {
      make_node(sy, make_node(sx, t1, t2), t3)
    }
    _ => x
  }
}

///|
fn balance(n : StatusNode) -> StatusNode {
  match n {
    Empty => Empty
    Node(s, _, l, r) => {
      let bf = height(l) - height(r)
      if bf > 1 {
        match l {
          Node(_, _, ll, lr) => {
            if height(ll) >= height(lr) {
              rotate_right(n)
            } else {
              rotate_right(make_node(s, rotate_left(l), r))
            }
          }
          Empty => n
        }
      } else if bf < -1 {
        match r {
          Node(_, _, rl, rr) => {
            if height(rr) >= height(rl) {
              rotate_left(n)
            } else {
              rotate_left(make_node(s, l, rotate_right(r)))
            }
          }
          Empty => n
        }
      } else {
        n
      }
    }
  }
}

///| Compare two active segments at sweep coordinate `x_sweep`.
/// If `post_event` is false, ties in y are broken by DESCENDING slope (pre-event order).
/// If `post_event` is true, ties in y are broken by ASCENDING slope (post-event order).
pub fn compare_active_segs(
  a : Segment,
  b : Segment,
  x_sweep : Rat,
  post_event : Bool,
) -> Int {
  if a.id == b.id {
    return 0
  }
  let ya = a.eval_y(x_sweep)
  let yb = b.eval_y(x_sweep)
  let cy = ya.cmp(yb)
  if cy != 0 {
    return cy
  }
  let cs = compare_slope(a, b)
  if cs != 0 {
    return if post_event { cs } else { -cs }
  }
  a.id.compare(b.id)
}

///| Insert segment into GC AVL sweep-status tree
pub fn avl_insert(
  node : StatusNode,
  seg : Segment,
  x_sweep : Rat,
  post_event : Bool,
) -> StatusNode {
  match node {
    Empty => make_node(seg, Empty, Empty)
    Node(s, _, l, r) => {
      let c = compare_active_segs(seg, s, x_sweep, post_event)
      if c < 0 {
        balance(make_node(s, avl_insert(l, seg, x_sweep, post_event), r))
      } else if c > 0 {
        balance(make_node(s, l, avl_insert(r, seg, x_sweep, post_event)))
      } else {
        node
      }
    }
  }
}

///|
fn min_node(node : StatusNode) -> Segment? {
  match node {
    Empty => None
    Node(s, _, Empty, _) => Some(s)
    Node(_, _, l, _) => min_node(l)
  }
}

///| Remove segment from GC AVL sweep-status tree
pub fn avl_delete(
  node : StatusNode,
  seg : Segment,
  x_sweep : Rat,
  post_event : Bool,
) -> StatusNode {
  match node {
    Empty => Empty
    Node(s, _, l, r) => {
      let c = compare_active_segs(seg, s, x_sweep, post_event)
      if c < 0 {
        balance(make_node(s, avl_delete(l, seg, x_sweep, post_event), r))
      } else if c > 0 {
        balance(make_node(s, l, avl_delete(r, seg, x_sweep, post_event)))
      } else {
        match (l, r) {
          (Empty, _) => r
          (_, Empty) => l
          _ => {
            match min_node(r) {
              Some(succ) => {
                balance(make_node(succ, l, avl_delete(r, succ, x_sweep, post_event)))
              }
              None => l
            }
          }
        }
      }
    }
  }
}

///| Collect all active segments passing through event point `p` (ordered pre-event)
pub fn avl_collect_through(
  node : StatusNode,
  p : RatPoint,
  lower_out : Array[Segment],
  interior_out : Array[Segment],
) -> Unit {
  match node {
    Empty => ()
    Node(s, _, l, r) => {
      if s.is_vert {
        let sx = Rat::new(@bigint.BigInt::from_int64(s.x1), @bigint.BigInt::from_int(1))
        let sy1 = Rat::new(@bigint.BigInt::from_int64(s.y1), @bigint.BigInt::from_int(1))
        let sy2 = Rat::new(@bigint.BigInt::from_int64(s.y2), @bigint.BigInt::from_int(1))
        let cy = sy1.cmp(p.y)
        if sx == p.x && sy1 <= p.y && sy2 >= p.y {
          avl_collect_through(l, p, lower_out, interior_out)
          if sy2 == p.y {
            lower_out.push(s)
          } else {
            interior_out.push(s)
          }
          avl_collect_through(r, p, lower_out, interior_out)
        } else if cy < 0 {
          avl_collect_through(r, p, lower_out, interior_out)
        } else {
          avl_collect_through(l, p, lower_out, interior_out)
        }
      } else {
        let ys = s.eval_y(p.x)
        let c = ys.cmp(p.y)
        if c < 0 {
          avl_collect_through(r, p, lower_out, interior_out)
        } else if c > 0 {
          avl_collect_through(l, p, lower_out, interior_out)
        } else {
          avl_collect_through(l, p, lower_out, interior_out)
          let rx = Rat::new(@bigint.BigInt::from_int64(s.x2), @bigint.BigInt::from_int(1))
          let ry = Rat::new(@bigint.BigInt::from_int64(s.y2), @bigint.BigInt::from_int(1))
          if rx == p.x && ry == p.y {
            lower_out.push(s)
          } else {
            interior_out.push(s)
          }
          avl_collect_through(r, p, lower_out, interior_out)
        }
      }
    }
  }
}

///| Find predecessor of `target` in AVL tree at `x_sweep`
pub fn avl_predecessor(
  node : StatusNode,
  target : Segment,
  x_sweep : Rat,
  post_event : Bool,
) -> Segment? {
  let mut cur = node
  let mut best : Segment? = None
  while true {
    match cur {
      Empty => break
      Node(s, _, l, r) => {
        let c = compare_active_segs(s, target, x_sweep, post_event)
        if c < 0 {
          best = Some(s)
          cur = r
        } else {
          cur = l
        }
      }
    }
  }
  best
}

///| Find successor of `target` in AVL tree at `x_sweep`
pub fn avl_successor(
  node : StatusNode,
  target : Segment,
  x_sweep : Rat,
  post_event : Bool,
) -> Segment? {
  let mut cur = node
  let mut best : Segment? = None
  while true {
    match cur {
      Empty => break
      Node(s, _, l, r) => {
        let c = compare_active_segs(s, target, x_sweep, post_event)
        if c > 0 {
          best = Some(s)
          cur = l
        } else {
          cur = r
        }
      }
    }
  }
  best
}

///| Find tightest left & right neighbor segments bracketing vertical query `p`
pub fn avl_neighbors_of_point(
  node : StatusNode,
  p : RatPoint,
) -> (Segment?, Segment?) {
  let mut cur = node
  let mut left_nb : Segment? = None
  let mut right_nb : Segment? = None
  while true {
    match cur {
      Empty => break
      Node(s, _, l, r) => {
        let ys = s.eval_y(p.x)
        if ys < p.y {
          left_nb = Some(s)
          cur = r
        } else {
          right_nb = Some(s)
          cur = l
        }
      }
    }
  }
  (left_nb, right_nb)
}
