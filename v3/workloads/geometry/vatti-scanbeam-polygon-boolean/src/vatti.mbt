pub struct VattiClipper {
  clip_type : ClipType
  fill_rule : FillRule
  minima_list : Array[LocalMinima]
  scanbeam : @priority_queue.PriorityQueue[ScanY]
  out_recs : Array[OutRec]
  mut ael_head : TEdge?
  mut next_edge_id : Int
  mut next_op_id : Int
  mut last_sb_y : Int64
  mut has_last_sb : Bool
}

pub fn VattiClipper::new(clip_type : ClipType, fill_rule : FillRule) -> VattiClipper {
  {
    clip_type,
    fill_rule,
    minima_list: [],
    scanbeam: @priority_queue.from_array([]),
    out_recs: [],
    ael_head: None,
    next_edge_id: 0,
    next_op_id: 0,
    last_sb_y: 0L,
    has_last_sb: false,
  }
}

fn is_horizontal(e : TEdge) -> Bool {
  e.bot.y == e.top.y
}

fn compute_dx(bot : IPoint, top : IPoint) -> Double {
  let dy = top.y - bot.y
  if dy == 0L {
    1.0e30
  } else {
    (top.x - bot.x).to_double() / dy.to_double()
  }
}

fn top_x(e : TEdge, curr_y : Int64) -> Int64 {
  if is_horizontal(e) {
    e.curr.x
  } else if curr_y == e.top.y {
    e.top.x
  } else {
    e.bot.x +
    ((curr_y - e.bot.y).to_double() * e.dx).round().to_int64()
  }
}

fn clean_ring(raw : Array[IPoint]) -> Array[IPoint] raise ClipError {
  let tmp : Array[IPoint] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let p = raw[i]
    if tmp.length() == 0 || tmp[tmp.length() - 1] != p {
      tmp.push(p)
    }
  }
  if tmp.length() > 1 && tmp[0] == tmp[tmp.length() - 1] {
    let _ = tmp.pop()
  }
  if tmp.length() < 3 {
    raise DegenerateRing
  }
  let res : Array[IPoint] = []
  let n = tmp.length()
  for i = 0; i < n; i = i + 1 {
    let prev = tmp[(i + n - 1) % n]
    let cur = tmp[i]
    let next = tmp[(i + 1) % n]
    let cross = (cur.x - prev.x) * (next.y - cur.y) -
      (cur.y - prev.y) * (next.x - cur.x)
    if cross != 0L {
      res.push(cur)
    }
  }
  if res.length() < 3 {
    raise DegenerateRing
  }
  res
}

fn VattiClipper::make_edge(
  self : VattiClipper,
  p0 : IPoint,
  p1 : IPoint,
  poly_type : PolyType,
) -> TEdge {
  let (bot, top, wd) = if p0.y < p1.y {
    (p0, p1, 1)
  } else if p0.y > p1.y {
    (p1, p0, -1)
  } else if p0.x < p1.x {
    (p0, p1, 1)
  } else {
    (p1, p0, -1)
  }
  let e : TEdge = {
    id: self.next_edge_id,
    bot,
    top,
    curr: bot,
    dx: compute_dx(bot, top),
    poly_type,
    side: Left,
    wind_delta: wd,
    wind_cnt: 0,
    wind_cnt2: 0,
    out_idx: -1,
    next_in_lml: None,
    is_maxima: false,
    max_pair: None,
    in_ael: false,
    prev_in_ael: None,
    next_in_ael: None,
  }
  self.next_edge_id += 1
  e
}

pub fn VattiClipper::add_polygon(
  self : VattiClipper,
  raw_pts : Array[IPoint],
  poly_type : PolyType,
) -> Unit raise ClipError {
  let pts = clean_ring(raw_pts)
  let n = pts.length()

  let mut min_idx = 0
  for i = 1; i < n; i = i + 1 {
    if pts[i].y < pts[min_idx].y ||
      (pts[i].y == pts[min_idx].y && pts[i].x < pts[min_idx].x) {
      min_idx = i
    }
  }

  let ring : Array[IPoint] = []
  for i = 0; i < n; i = i + 1 {
    ring.push(pts[(min_idx + i) % n])
  }

  let edges : Array[TEdge] = []
  for i = 0; i < n; i = i + 1 {
    let a = ring[i]
    let b = ring[(i + 1) % n]
    edges.push(self.make_edge(a, b, poly_type))
  }

  // Build upward chains and pair local maxima
  for i = 0; i < n; i = i + 1 {
    let prev_i = (i + n - 1) % n
    let e_in = edges[prev_i]
    let e_out = edges[i]
    let prev_goes_up = e_in.wind_delta == -1 && !is_horizontal(e_in)
    let next_goes_up = e_out.wind_delta == 1 && !is_horizontal(e_out)
    let prev_horiz = is_horizontal(e_in)
    let next_horiz = is_horizontal(e_out)

    if prev_goes_up && next_goes_up {
      let fwd = self.build_up_chain(edges, i, 1)
      let bwd = self.build_up_chain(edges, prev_i, -1)
      let (lb, rb) = if bwd.dx > fwd.dx { (bwd, fwd) } else { (fwd, bwd) }
      lb.side = Left
      rb.side = Right
      self.minima_list.push({
        y: lb.bot.y,
        left_bound: Some(lb),
        right_bound: Some(rb),
      })
    } else if prev_horiz && next_goes_up {
      // e_in goes ring[prev_i] -> ring[i], where ring[prev_i] is bwd.bot and ring[i] is fwd.bot
      let prev2_i = (prev_i + n - 1) % n
      let e_prev2 = edges[prev2_i]
      if e_prev2.wind_delta == -1 && !is_horizontal(e_prev2) {
        let fwd = self.build_up_chain(edges, i, 1)
        let bwd = self.build_up_chain(edges, prev2_i, -1)
        e_in.curr = bwd.bot
        e_in.dx = if fwd.bot.x < bwd.bot.x { -1.0e30 } else { 1.0e30 }
        e_in.next_in_lml = Some(fwd)
        let (lb, rb) = if bwd.bot.x <= fwd.bot.x {
          (bwd, e_in)
        } else {
          (e_in, bwd)
        }
        lb.side = Left
        rb.side = Right
        self.minima_list.push({
          y: lb.bot.y,
          left_bound: Some(lb),
          right_bound: Some(rb),
        })
      }
    } else if next_horiz && prev_goes_up {
      // e_out goes ring[i] -> ring[next2_i], where ring[i] is bwd.bot and ring[next2_i] is fwd.bot
      let next2_i = (i + 1) % n
      let e_next2 = edges[next2_i]
      if e_next2.wind_delta == 1 && !is_horizontal(e_next2) {
        let fwd = self.build_up_chain(edges, next2_i, 1)
        let bwd = self.build_up_chain(edges, prev_i, -1)
        e_out.curr = bwd.bot
        e_out.dx = if fwd.bot.x < bwd.bot.x { -1.0e30 } else { 1.0e30 }
        e_out.next_in_lml = Some(fwd)
        let (lb, rb) = if bwd.bot.x <= fwd.bot.x {
          (bwd, e_out)
        } else {
          (e_out, bwd)
        }
        lb.side = Left
        rb.side = Right
        self.minima_list.push({
          y: lb.bot.y,
          left_bound: Some(lb),
          right_bound: Some(rb),
        })
      }
    }
  }

  // Wire local maxima pairs explicitly
  for i = 0; i < n; i = i + 1 {
    let prev_i = (i + n - 1) % n
    let e_in = edges[prev_i]
    let e_out = edges[i]
    // Sharp maxima: e_in goes UP (wind_delta == 1), e_out goes DOWN (wind_delta == -1)
    if e_in.wind_delta == 1 && !is_horizontal(e_in) &&
      e_out.wind_delta == -1 && !is_horizontal(e_out) {
      e_in.is_maxima = true
      e_out.is_maxima = true
      e_in.max_pair = Some(e_out)
      e_out.max_pair = Some(e_in)
    } else if is_horizontal(e_out) {
      let prev_up = e_in.wind_delta == 1 && !is_horizontal(e_in)
      let next2 = edges[(i + 1) % n]
      let next_dn = next2.wind_delta == -1 && !is_horizontal(next2)
      if prev_up && next_dn {
        // Flat top: e_in -> e_out (attached to fwd chain of e_in) -> next2
        e_out.is_maxima = true
        next2.is_maxima = true
        e_out.max_pair = Some(next2)
        next2.max_pair = Some(e_out)
      }
    }
  }
}

fn VattiClipper::build_up_chain(
  self : VattiClipper,
  edges : Array[TEdge],
  start_idx : Int,
  step : Int,
) -> TEdge {
  let _ = self
  let n = edges.length()
  let first = edges[start_idx]
  let mut cur = first
  let mut idx = start_idx
  let expected_wd = step
  let mut guard_cnt = 0
  while guard_cnt < n {
    guard_cnt += 1
    let nxt_idx = (idx + n + step) % n
    let nxt = edges[nxt_idx]
    if is_horizontal(nxt) {
      let nxt2_idx = (nxt_idx + n + step) % n
      let nxt2 = edges[nxt2_idx]
      if nxt2.wind_delta == expected_wd && !is_horizontal(nxt2) {
        cur.next_in_lml = Some(nxt)
        nxt.next_in_lml = Some(nxt2)
        cur = nxt2
        idx = nxt2_idx
        continue
      } else {
        // Flat top cap: only attach horizontal edge to forward (+1) chain
        if step == 1 {
          cur.next_in_lml = Some(nxt)
          nxt.is_maxima = true
        } else {
          cur.is_maxima = true
        }
        break
      }
    } else if nxt.wind_delta == expected_wd {
      cur.next_in_lml = Some(nxt)
      cur = nxt
      idx = nxt_idx
    } else {
      cur.is_maxima = true
      break
    }
  }
  first
}

fn is_contributing(
  e : TEdge,
  clip_type : ClipType,
  fill_rule : FillRule,
) -> Bool {
  let _ = fill_rule
  let self_ok = e.wind_cnt == 1 || e.wind_cnt == -1
  if !self_ok {
    return false
  }
  let wc2 = e.wind_cnt2
  match clip_type {
    Intersection => wc2 != 0
    Union => wc2 == 0
    Difference =>
      match e.poly_type {
        Subject => wc2 == 0
        Clip => wc2 != 0
      }
    Xor => true
  }
}

fn VattiClipper::set_edge_winding(self : VattiClipper, edge : TEdge) -> Unit {
  let mut subj_wc = 0
  let mut clip_wc = 0
  let mut e = self.ael_head
  while true {
    match e {
      None => break
      Some(cur) => {
        if cur.id == edge.id {
          break
        }
        if !is_horizontal(cur) {
          match cur.poly_type {
            Subject =>
              if self.fill_rule == EvenOdd {
                subj_wc = if subj_wc == 0 { 1 } else { 0 }
              } else {
                subj_wc += cur.wind_delta
              }
            Clip =>
              if self.fill_rule == EvenOdd {
                clip_wc = if clip_wc == 0 { 1 } else { 0 }
              } else {
                clip_wc += cur.wind_delta
              }
          }
        }
        e = cur.next_in_ael
      }
    }
  }
  match edge.poly_type {
    Subject => {
      if self.fill_rule == EvenOdd {
        edge.wind_cnt = 1
      } else {
        let nw = subj_wc + edge.wind_delta
        edge.wind_cnt = if subj_wc == 0 || nw == 0 { 1 } else { 2 }
      }
      edge.wind_cnt2 = clip_wc
    }
    Clip => {
      if self.fill_rule == EvenOdd {
        edge.wind_cnt = 1
      } else {
        let nw = clip_wc + edge.wind_delta
        edge.wind_cnt = if clip_wc == 0 || nw == 0 { 1 } else { 2 }
      }
      edge.wind_cnt2 = subj_wc
    }
  }
}

fn VattiClipper::recompute_all_windings(self : VattiClipper) -> Unit {
  let mut subj_wc = 0
  let mut clip_wc = 0
  let mut e = self.ael_head
  while true {
    match e {
      None => break
      Some(cur) => {
        if is_horizontal(cur) {
          cur.wind_cnt = 1
          cur.wind_cnt2 = match cur.poly_type {
            Subject => clip_wc
            Clip => subj_wc
          }
        } else {
          match cur.poly_type {
            Subject => {
              let old = subj_wc
              if self.fill_rule == EvenOdd {
                subj_wc = if subj_wc == 0 { 1 } else { 0 }
                cur.wind_cnt = 1
              } else {
                subj_wc += cur.wind_delta
                cur.wind_cnt = if old == 0 || subj_wc == 0 { 1 } else { 2 }
              }
              cur.wind_cnt2 = clip_wc
            }
            Clip => {
              let old = clip_wc
              if self.fill_rule == EvenOdd {
                clip_wc = if clip_wc == 0 { 1 } else { 0 }
                cur.wind_cnt = 1
              } else {
                clip_wc += cur.wind_delta
                cur.wind_cnt = if old == 0 || clip_wc == 0 { 1 } else { 2 }
              }
              cur.wind_cnt2 = subj_wc
            }
          }
        }
        e = cur.next_in_ael
      }
    }
  }
}

fn VattiClipper::insert_edge_into_ael(
  self : VattiClipper,
  edge : TEdge,
) -> Unit {
  if edge.in_ael {
    return
  }
  edge.in_ael = true
  let mut prev : TEdge? = None
  let mut next : TEdge? = self.ael_head
  while true {
    match next {
      None => break
      Some(n) =>
        if edge.curr.x > n.curr.x ||
          (edge.curr.x == n.curr.x && edge.dx > n.dx) {
          prev = Some(n)
          next = n.next_in_ael
        } else {
          break
        }
    }
  }
  edge.prev_in_ael = prev
  edge.next_in_ael = next
  match prev {
    Some(p) => p.next_in_ael = Some(edge)
    None => self.ael_head = Some(edge)
  }
  match next {
    Some(n) => n.prev_in_ael = Some(edge)
    None => ()
  }
}

fn VattiClipper::delete_from_ael(self : VattiClipper, e : TEdge) -> Unit {
  if !e.in_ael {
    return
  }
  e.in_ael = false
  let prev = e.prev_in_ael
  let next = e.next_in_ael
  match prev {
    Some(p) => p.next_in_ael = next
    None => self.ael_head = next
  }
  match next {
    Some(n) => n.prev_in_ael = prev
    None => ()
  }
  e.prev_in_ael = None
  e.next_in_ael = None
}

fn VattiClipper::swap_positions_in_ael(
  self : VattiClipper,
  e1 : TEdge,
  e2 : TEdge,
) -> Unit {
  if !e1.in_ael || !e2.in_ael {
    return
  }
  let ok = match e1.next_in_ael {
    Some(n) => n.id == e2.id
    None => false
  }
  if !ok {
    return
  }
  let prev = e1.prev_in_ael
  let next = e2.next_in_ael
  e2.prev_in_ael = prev
  e2.next_in_ael = Some(e1)
  e1.prev_in_ael = Some(e2)
  e1.next_in_ael = next
  match prev {
    Some(p) => p.next_in_ael = Some(e2)
    None => self.ael_head = Some(e2)
  }
  match next {
    Some(n) => n.prev_in_ael = Some(e1)
    None => ()
  }
}

fn VattiClipper::new_out_pt(self : VattiClipper, pt : IPoint) -> OutPt {
  let op : OutPt = { id: self.next_op_id, pt, next: None, prev: None }
  self.next_op_id += 1
  op.next = Some(op)
  op.prev = Some(op)
  op
}

fn op_next(op : OutPt) -> OutPt {
  match op.next {
    Some(n) => n
    None => op
  }
}

fn op_prev(op : OutPt) -> OutPt {
  match op.prev {
    Some(p) => p
    None => op
  }
}

fn VattiClipper::create_out_rec(self : VattiClipper) -> OutRec {
  let idx = self.out_recs.length()
  let rec : OutRec = { idx, pts: None }
  self.out_recs.push(rec)
  rec
}

fn VattiClipper::add_out_pt(
  self : VattiClipper,
  e : TEdge,
  pt : IPoint,
) -> Unit {
  if e.out_idx < 0 {
    return
  }
  let rec = self.out_recs[e.out_idx]
  let head = match rec.pts {
    Some(h) => h
    None => {
      let np = self.new_out_pt(pt)
      rec.pts = Some(np)
      return
    }
  }
  let to_front = e.side == Left
  if to_front && head.pt == pt {
    return
  }
  let tail = op_prev(head)
  if !to_front && tail.pt == pt {
    return
  }
  let np = self.new_out_pt(pt)
  np.next = Some(head)
  np.prev = Some(tail)
  tail.next = Some(np)
  head.prev = Some(np)
  if to_front {
    rec.pts = Some(np)
  }
}

fn reverse_out_pts(head : OutPt) -> OutPt {
  let mut cur = head
  let mut guard_cnt = 0
  while guard_cnt < 100000 {
    guard_cnt += 1
    let nxt = op_next(cur)
    cur.next = cur.prev
    cur.prev = Some(nxt)
    cur = nxt
    if cur.id == head.id {
      break
    }
  }
  op_next(head)
}

fn VattiClipper::update_out_idx_in_ael(
  self : VattiClipper,
  old_idx : Int,
  new_idx : Int,
  flip_side : Bool,
) -> Unit {
  let mut e = self.ael_head
  while true {
    match e {
      None => break
      Some(cur) => {
        if cur.out_idx == old_idx {
          cur.out_idx = new_idx
          if flip_side {
            cur.side = if cur.side == Left { Right } else { Left }
          }
        }
        e = cur.next_in_ael
      }
    }
  }
}

fn VattiClipper::add_local_min_poly(
  self : VattiClipper,
  e1 : TEdge,
  e2 : TEdge,
  pt : IPoint,
) -> Unit {
  let rec = self.create_out_rec()
  let op = self.new_out_pt(pt)
  rec.pts = Some(op)
  e1.out_idx = rec.idx
  e2.out_idx = rec.idx
  if e1.curr.x < e2.curr.x || (e1.curr.x == e2.curr.x && e1.dx < e2.dx) {
    e1.side = Left
    e2.side = Right
  } else {
    e2.side = Left
    e1.side = Right
  }
}

fn VattiClipper::append_polygon(
  self : VattiClipper,
  e1 : TEdge,
  e2 : TEdge,
) -> Unit {
  let idx1 = e1.out_idx
  let idx2 = e2.out_idx
  if idx1 < 0 || idx2 < 0 || idx1 == idx2 {
    return
  }
  let out1 = self.out_recs[idx1]
  let out2 = self.out_recs[idx2]
  let l1 = match out1.pts {
    Some(p) => p
    None => return
  }
  let l2 = match out2.pts {
    Some(p) => p
    None => return
  }
  let r1 = op_prev(l1)
  let r2 = op_prev(l2)

  let mut flip_side = false
  match (e1.side, e2.side) {
    (Right, Left) => {
      r1.next = Some(l2)
      l2.prev = Some(r1)
      r2.next = Some(l1)
      l1.prev = Some(r2)
    }
    (Left, Right) => {
      r2.next = Some(l1)
      l1.prev = Some(r2)
      r1.next = Some(l2)
      l2.prev = Some(r1)
      out1.pts = Some(l2)
    }
    (Left, Left) => {
      let rl2 = reverse_out_pts(l2)
      let rr2 = op_prev(rl2)
      rr2.next = Some(l1)
      l1.prev = Some(rr2)
      r1.next = Some(rl2)
      rl2.prev = Some(r1)
      out1.pts = Some(rl2)
      flip_side = true
    }
    (Right, Right) => {
      let rl2 = reverse_out_pts(l2)
      let rr2 = op_prev(rl2)
      r1.next = Some(rl2)
      rl2.prev = Some(r1)
      rr2.next = Some(l1)
      l1.prev = Some(rr2)
      flip_side = true
    }
  }
  out2.pts = None
  e1.out_idx = -1
  e2.out_idx = -1
  self.update_out_idx_in_ael(idx2, idx1, flip_side)
}

fn VattiClipper::add_local_max_poly(
  self : VattiClipper,
  e1 : TEdge,
  e2 : TEdge,
  pt : IPoint,
) -> Unit {
  self.add_out_pt(e1, pt)
  if e1.out_idx == e2.out_idx {
    e1.out_idx = -1
    e2.out_idx = -1
  } else {
    self.append_polygon(e1, e2)
  }
}

fn VattiClipper::push_scanbeam(self : VattiClipper, y : Int64) -> Unit {
  self.scanbeam.push({ y, })
}

fn VattiClipper::pop_scanbeam(self : VattiClipper) -> Int64? {
  while !self.scanbeam.is_empty() {
    let sy = match self.scanbeam.pop() {
      Some(v) => v.y
      None => return None
    }
    if !self.has_last_sb || sy != self.last_sb_y {
      self.last_sb_y = sy
      self.has_last_sb = true
      return Some(sy)
    }
  }
  None
}

fn intersect_edges_pt(e1 : TEdge, e2 : TEdge) -> IPoint {
  if e1.dx == e2.dx {
    return ipoint(e1.curr.x, e1.curr.y)
  }
  let b1 = e1.bot.x.to_double() - e1.dx * e1.bot.y.to_double()
  let b2 = e2.bot.x.to_double() - e2.dx * e2.bot.y.to_double()
  let q = (b2 - b1) / (e1.dx - e2.dx)
  let iy = q.round().to_int64()
  let ix = if e1.dx.abs() < e2.dx.abs() {
    (e1.dx * q + b1).round().to_int64()
  } else {
    (e2.dx * q + b2).round().to_int64()
  }
  ipoint(ix, iy)
}

fn VattiClipper::intersect_edges(
  self : VattiClipper,
  e1 : TEdge,
  e2 : TEdge,
  pt : IPoint,
) -> Unit {
  let e1_contrib = e1.out_idx >= 0
  let e2_contrib = e2.out_idx >= 0

  if e1.poly_type == e2.poly_type {
    if e1_contrib {
      self.add_out_pt(e1, pt)
    }
    if e2_contrib {
      self.add_out_pt(e2, pt)
    }
    let tmp = e1.out_idx
    e1.out_idx = e2.out_idx
    e2.out_idx = tmp
    if self.fill_rule != EvenOdd {
      let ts = e1.side
      e1.side = e2.side
      e2.side = ts
    }
    return
  }

  if !is_horizontal(e2) || (e1.bot.y < pt.y && pt.y < e1.top.y) {
    if self.fill_rule == EvenOdd {
      e1.wind_cnt2 = if e1.wind_cnt2 == 0 { 1 } else { 0 }
    } else {
      e1.wind_cnt2 += e2.wind_delta
    }
  }
  if !is_horizontal(e1) || (e2.bot.y < pt.y && pt.y < e2.top.y) {
    if self.fill_rule == EvenOdd {
      e2.wind_cnt2 = if e2.wind_cnt2 == 0 { 1 } else { 0 }
    } else {
      e2.wind_cnt2 += e1.wind_delta
    }
  }

  if e1_contrib && e2_contrib {
    let e1_still = is_contributing(e1, self.clip_type, self.fill_rule)
    let e2_still = is_contributing(e2, self.clip_type, self.fill_rule)
    if !e1_still && !e2_still {
      self.add_local_max_poly(e1, e2, pt)
    } else {
      self.add_out_pt(e1, pt)
      self.add_out_pt(e2, pt)
      let tmp = e1.out_idx
      e1.out_idx = e2.out_idx
      e2.out_idx = tmp
      let ts = e1.side
      e1.side = e2.side
      e2.side = ts
    }
  } else if e1_contrib {
    self.add_out_pt(e1, pt)
    let tmp = e1.out_idx
    e1.out_idx = e2.out_idx
    e2.out_idx = tmp
    let ts = e1.side
    e1.side = e2.side
    e2.side = ts
  } else if e2_contrib {
    self.add_out_pt(e2, pt)
    let tmp = e1.out_idx
    e1.out_idx = e2.out_idx
    e2.out_idx = tmp
    let ts = e1.side
    e1.side = e2.side
    e2.side = ts
  } else {
    let e1_now = is_contributing(e1, self.clip_type, self.fill_rule)
    let e2_now = is_contributing(e2, self.clip_type, self.fill_rule)
    if e1_now && e2_now {
      self.add_local_min_poly(e1, e2, pt)
    }
  }
}

fn VattiClipper::insert_local_minima_into_ael(
  self : VattiClipper,
  bot_y : Int64,
  lm_idx_ref : Ref[Int],
) -> Unit {
  while lm_idx_ref.val < self.minima_list.length() {
    let lm = self.minima_list[lm_idx_ref.val]
    if lm.y != bot_y {
      break
    }
    lm_idx_ref.val += 1
    let lb = match lm.left_bound {
      Some(e) => e
      None => continue
    }
    let rb = match lm.right_bound {
      Some(e) => e
      None => continue
    }
    self.insert_edge_into_ael(lb)
    self.insert_edge_into_ael(rb)
    self.set_edge_winding(lb)
    self.set_edge_winding(rb)
    if !is_horizontal(lb) && !is_horizontal(rb) {
      if is_contributing(lb, self.clip_type, self.fill_rule) &&
        is_contributing(rb, self.clip_type, self.fill_rule) {
        self.add_local_min_poly(lb, rb, lb.bot)
      }
    } else {
      // One edge is horizontal starting at its curr; check contribution on non-horizontal partner
      let nh = if is_horizontal(lb) { rb } else { lb }
      let h = if is_horizontal(lb) { lb } else { rb }
      if is_contributing(nh, self.clip_type, self.fill_rule) {
        self.add_local_min_poly(h, nh, h.curr)
      }
    }
    if !is_horizontal(lb) {
      self.push_scanbeam(lb.top.y)
    }
    if !is_horizontal(rb) {
      self.push_scanbeam(rb.top.y)
    }
  }
}

fn VattiClipper::process_horizontals(self : VattiClipper, y : Int64) -> Unit {
  let mut changed = true
  let mut guard_cnt = 0
  while changed && guard_cnt < 256 {
    changed = false
    guard_cnt += 1
    let mut e = self.ael_head
    while true {
      match e {
        None => break
        Some(h_edge) => {
          let nxt = h_edge.next_in_ael
          if is_horizontal(h_edge) && h_edge.bot.y == y {
            changed = true
            let target_x = if h_edge.curr.x == h_edge.bot.x {
              h_edge.top.x
            } else {
              h_edge.bot.x
            }
            let goes_right = target_x > h_edge.curr.x
            if goes_right {
              let mut scan = h_edge.next_in_ael
              while true {
                match scan {
                  None => break
                  Some(s) =>
                    if s.curr.x <= target_x {
                      if h_edge.is_maxima {
                        match h_edge.max_pair {
                          Some(mp) =>
                            if mp.id == s.id {
                              break
                            }
                          None => ()
                        }
                      }
                      let next_s = s.next_in_ael
                      let ip = ipoint(s.curr.x, y)
                      self.intersect_edges(h_edge, s, ip)
                      self.swap_positions_in_ael(h_edge, s)
                      scan = next_s
                    } else {
                      break
                    }
                }
              }
            } else {
              let mut scan = h_edge.prev_in_ael
              while true {
                match scan {
                  None => break
                  Some(s) =>
                    if s.curr.x >= target_x {
                      if h_edge.is_maxima {
                        match h_edge.max_pair {
                          Some(mp) =>
                            if mp.id == s.id {
                              break
                            }
                          None => ()
                        }
                      }
                      let prev_s = s.prev_in_ael
                      let ip = ipoint(s.curr.x, y)
                      self.intersect_edges(s, h_edge, ip)
                      self.swap_positions_in_ael(s, h_edge)
                      scan = prev_s
                    } else {
                      break
                    }
                }
              }
            }

            if h_edge.is_maxima {
              match h_edge.max_pair {
                Some(mp) =>
                  if mp.in_ael {
                    if h_edge.out_idx >= 0 && mp.out_idx >= 0 {
                      self.add_local_max_poly(h_edge, mp, ipoint(target_x, y))
                    } else if h_edge.out_idx >= 0 {
                      self.add_out_pt(h_edge, ipoint(target_x, y))
                    } else if mp.out_idx >= 0 {
                      self.add_out_pt(mp, ipoint(target_x, y))
                    }
                    self.delete_from_ael(mp)
                  }
                None =>
                  if h_edge.out_idx >= 0 {
                    self.add_out_pt(h_edge, ipoint(target_x, y))
                  }
              }
              self.delete_from_ael(h_edge)
            } else {
              if h_edge.out_idx >= 0 {
                self.add_out_pt(h_edge, ipoint(target_x, y))
              }
              match h_edge.next_in_lml {
                Some(ne) => {
                  ne.curr = ipoint(target_x, y)
                  ne.out_idx = h_edge.out_idx
                  ne.side = h_edge.side
                  ne.wind_cnt = h_edge.wind_cnt
                  ne.wind_cnt2 = h_edge.wind_cnt2
                  self.delete_from_ael(h_edge)
                  self.insert_edge_into_ael(ne)
                  self.push_scanbeam(ne.top.y)
                }
                None => self.delete_from_ael(h_edge)
              }
            }
            break
          }
          e = nxt
        }
      }
    }
  }
}

fn VattiClipper::process_intersections(
  self : VattiClipper,
  bot_y : Int64,
  top_y : Int64,
) -> Unit raise ClipError {
  let sel : Array[TEdge] = []
  let mut e = self.ael_head
  while true {
    match e {
      None => break
      Some(cur) => {
        sel.push(cur)
        e = cur.next_in_ael
      }
    }
  }
  let n = sel.length()
  if n < 2 {
    return
  }
  let top_xs : Array[Int64] = []
  for i = 0; i < n; i = i + 1 {
    top_xs.push(top_x(sel[i], top_y))
  }

  let nodes : Array[IntersectNode] = []
  let mut swapped = true
  let mut iter = 0
  while swapped {
    swapped = false
    iter += 1
    if iter > n * n + 16 {
      raise ScanbeamOverflow
    }
    for i = 0; i < n - 1; i = i + 1 {
      if top_xs[i] > top_xs[i + 1] {
        let e1 = sel[i]
        let e2 = sel[i + 1]
        let mut ip = intersect_edges_pt(e1, e2)
        if ip.y < bot_y {
          ip = ipoint(ip.x, bot_y)
        }
        if ip.y > top_y {
          ip = ipoint(ip.x, top_y)
        }
        nodes.push({ edge1: e1, edge2: e2, pt: ip })
        sel[i] = e2
        sel[i + 1] = e1
        let tx = top_xs[i]
        top_xs[i] = top_xs[i + 1]
        top_xs[i + 1] = tx
        swapped = true
      }
    }
  }

  if nodes.length() == 0 {
    return
  }

  nodes.sort_by(fn(a, b) {
    if a.pt.y < b.pt.y {
      -1
    } else if a.pt.y > b.pt.y {
      1
    } else if a.pt.x < b.pt.x {
      -1
    } else if a.pt.x > b.pt.x {
      1
    } else {
      0
    }
  })

  for i = 0; i < nodes.length(); i = i + 1 {
    let nd = nodes[i]
    let e1 = nd.edge1
    let e2 = nd.edge2
    let are_adj = match e1.next_in_ael {
      Some(n1) => n1.id == e2.id
      None => false
    }
    if are_adj {
      self.intersect_edges(e1, e2, nd.pt)
      self.swap_positions_in_ael(e1, e2)
    } else {
      for j = i + 1; j < nodes.length(); j = j + 1 {
        let nj = nodes[j]
        let adj_j = match nj.edge1.next_in_ael {
          Some(nx) => nx.id == nj.edge2.id
          None => false
        }
        if adj_j {
          nodes[j] = nd
          self.intersect_edges(nj.edge1, nj.edge2, nj.pt)
          self.swap_positions_in_ael(nj.edge1, nj.edge2)
          break
        }
      }
    }
  }
}

fn VattiClipper::process_edges_at_top_of_scanbeam(
  self : VattiClipper,
  top_y : Int64,
) -> Unit {
  let active : Array[TEdge] = []
  let mut e = self.ael_head
  while true {
    match e {
      None => break
      Some(cur) => {
        cur.curr = ipoint(top_x(cur, top_y), top_y)
        active.push(cur)
        e = cur.next_in_ael
      }
    }
  }

  for i = 0; i < active.length(); i = i + 1 {
    let cur = active[i]
    if !cur.in_ael || cur.top.y != top_y {
      continue
    }
    if cur.is_maxima {
      match cur.max_pair {
        Some(mp) =>
          if mp.in_ael && !is_horizontal(mp) && mp.top.y == top_y {
            if cur.out_idx >= 0 && mp.out_idx >= 0 {
              self.add_local_max_poly(cur, mp, cur.top)
            } else if cur.out_idx >= 0 {
              self.add_out_pt(cur, cur.top)
            } else if mp.out_idx >= 0 {
              self.add_out_pt(mp, cur.top)
            }
            self.delete_from_ael(cur)
            self.delete_from_ael(mp)
          } else {
            // Wait if max_pair is an incoming horizontal edge not yet swept
            if !is_horizontal(mp) {
              if cur.out_idx >= 0 {
                self.add_out_pt(cur, cur.top)
              }
              self.delete_from_ael(cur)
            }
          }
        None => {
          if cur.out_idx >= 0 {
            self.add_out_pt(cur, cur.top)
          }
          self.delete_from_ael(cur)
        }
      }
    } else {
      match cur.next_in_lml {
        Some(ne) => {
          if cur.out_idx >= 0 {
            self.add_out_pt(cur, cur.top)
          }
          ne.curr = cur.top
          if is_horizontal(ne) {
            ne.dx = if ne.curr.x == ne.top.x { -1.0e30 } else { 1.0e30 }
          }
          ne.out_idx = cur.out_idx
          ne.side = cur.side
          ne.wind_cnt = cur.wind_cnt
          ne.wind_cnt2 = cur.wind_cnt2
          self.delete_from_ael(cur)
          self.insert_edge_into_ael(ne)
          if !is_horizontal(ne) {
            self.push_scanbeam(ne.top.y)
          }
        }
        None => {
          if cur.out_idx >= 0 {
            self.add_out_pt(cur, cur.top)
          }
          self.delete_from_ael(cur)
        }
      }
    }
  }
  self.process_horizontals(top_y)
  self.recompute_all_windings()
}

pub fn VattiClipper::execute(self : VattiClipper) -> Array[Array[IPoint]] raise ClipError {
  self.minima_list.sort_by(fn(a, b) {
    if a.y < b.y {
      -1
    } else if a.y > b.y {
      1
    } else {
      0
    }
  })
  for i = 0; i < self.minima_list.length(); i = i + 1 {
    self.push_scanbeam(self.minima_list[i].y)
  }

  let lm_idx_ref : Ref[Int] = { val: 0 }
  let mut bot_y = match self.pop_scanbeam() {
    Some(y) => y
    None => return []
  }

  let mut iter = 0
  while iter < 10000 {
    iter += 1
    self.insert_local_minima_into_ael(bot_y, lm_idx_ref)
    self.process_horizontals(bot_y)
    self.recompute_all_windings()
    let top_y = match self.pop_scanbeam() {
      Some(y) => y
      None => break
    }
    self.process_intersections(bot_y, top_y)
    self.process_edges_at_top_of_scanbeam(top_y)
    bot_y = top_y
  }

  let result : Array[Array[IPoint]] = []
  for i = 0; i < self.out_recs.length(); i = i + 1 {
    let rec = self.out_recs[i]
    match rec.pts {
      None => ()
      Some(head) => {
        let ring : Array[IPoint] = []
        let mut cur = head
        let mut cnt = 0
        while cnt < 50000 {
          cnt += 1
          ring.push(cur.pt)
          cur = op_next(cur)
          if cur.id == head.id {
            break
          }
        }
        if ring.length() >= 3 && poly_signed_area2(ring) != 0L {
          result.push(ring)
        }
      }
    }
  }
  fix_output_orientations(result)
  result
}

fn point_in_ring(pt : IPoint, ring : Array[IPoint]) -> Bool {
  let n = ring.length()
  let mut inside = false
  let mut j = n - 1
  for i = 0; i < n; i = i + 1 {
    let a = ring[i]
    let b = ring[j]
    if (a.y > pt.y) != (b.y > pt.y) {
      let x_int = a.x.to_double() +
        (pt.y - a.y).to_double() * (b.x - a.x).to_double() /
        (b.y - a.y).to_double()
      if pt.x.to_double() < x_int {
        inside = !inside
      }
    }
    j = i
  }
  inside
}

fn fix_output_orientations(rings : Array[Array[IPoint]]) -> Unit {
  let n = rings.length()
  for i = 0; i < n; i = i + 1 {
    let r = rings[i]
    let mut depth = 0
    let probe = r[0]
    for j = 0; j < n; j = j + 1 {
      if i != j && point_in_ring(probe, rings[j]) {
        depth += 1
      }
    }
    let area2 = poly_signed_area2(r)
    let want_neg = (depth & 1) == 1
    if (want_neg && area2 > 0L) || (!want_neg && area2 < 0L) {
      r.rev_in_place()
    }
  }
}
