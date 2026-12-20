// AVL-balanced parabolic beachline tree + Fortune sweep-line Voronoi diagram builder.

priv struct BeachNode {
  is_leaf : Bool
  mut parent : Int
  mut left : Int
  mut right : Int
  mut height : Int
  // Leaf fields:
  site_idx : Int
  mut circle_event : Int
  mut prev_arc : Int
  mut next_arc : Int
  mut left_bp : Int
  mut right_bp : Int
  // Internal breakpoint fields:
  mut l_arc : Int
  mut r_arc : Int
  mut edge_idx : Int
}

pub struct VoronoiDiagram {
  vertices_x : Array[Double]
  vertices_y : Array[Double]
  edges : Array[VEdge]
}

priv struct Beachline {
  nodes : Array[BeachNode]
  mut root : Int
}

fn Beachline::new() -> Beachline {
  { nodes: [], root: -1 }
}

fn Beachline::alloc_leaf(self : Beachline, site_idx : Int) -> Int {
  let id = self.nodes.length()
  self.nodes.push({
    is_leaf: true,
    parent: -1,
    left: -1,
    right: -1,
    height: 1,
    site_idx,
    circle_event: -1,
    prev_arc: -1,
    next_arc: -1,
    left_bp: -1,
    right_bp: -1,
    l_arc: -1,
    r_arc: -1,
    edge_idx: -1,
  })
  id
}

fn Beachline::alloc_bp(
  self : Beachline,
  l_arc : Int,
  r_arc : Int,
  edge_idx : Int,
) -> Int {
  let id = self.nodes.length()
  self.nodes.push({
    is_leaf: false,
    parent: -1,
    left: -1,
    right: -1,
    height: 1,
    site_idx: -1,
    circle_event: -1,
    prev_arc: -1,
    next_arc: -1,
    left_bp: -1,
    right_bp: -1,
    l_arc,
    r_arc,
    edge_idx,
  })
  id
}

fn Beachline::node_height(self : Beachline, idx : Int) -> Int {
  if idx < 0 { 0 } else { self.nodes[idx].height }
}

fn Beachline::update_height(self : Beachline, idx : Int) -> Unit {
  let hl = self.node_height(self.nodes[idx].left)
  let hr = self.node_height(self.nodes[idx].right)
  self.nodes[idx].height = (if hl > hr { hl } else { hr }) + 1
}

fn Beachline::replace_child(
  self : Beachline,
  parent : Int,
  old_child : Int,
  new_child : Int,
) -> Unit {
  if new_child >= 0 {
    self.nodes[new_child].parent = parent
  }
  if parent < 0 {
    self.root = new_child
  } else if self.nodes[parent].left == old_child {
    self.nodes[parent].left = new_child
  } else {
    self.nodes[parent].right = new_child
  }
}

fn Beachline::rotate_left(self : Beachline, x : Int) -> Int {
  let y = self.nodes[x].right
  let b = self.nodes[y].left
  let p = self.nodes[x].parent
  self.replace_child(p, x, y)
  self.nodes[y].left = x
  self.nodes[x].parent = y
  self.nodes[x].right = b
  if b >= 0 {
    self.nodes[b].parent = x
  }
  self.update_height(x)
  self.update_height(y)
  y
}

fn Beachline::rotate_right(self : Beachline, y : Int) -> Int {
  let x = self.nodes[y].left
  let b = self.nodes[x].right
  let p = self.nodes[y].parent
  self.replace_child(p, y, x)
  self.nodes[x].right = y
  self.nodes[y].parent = x
  self.nodes[y].left = b
  if b >= 0 {
    self.nodes[b].parent = y
  }
  self.update_height(y)
  self.update_height(x)
  x
}

fn Beachline::rebalance_up(self : Beachline, start : Int) -> Unit {
  let mut cur = start
  while cur >= 0 {
    if !self.nodes[cur].is_leaf {
      self.update_height(cur)
      let hl = self.node_height(self.nodes[cur].left)
      let hr = self.node_height(self.nodes[cur].right)
      let bal = hl - hr
      if bal > 1 {
        let l = self.nodes[cur].left
        if self.node_height(self.nodes[l].left) <
          self.node_height(self.nodes[l].right) {
          let _ = self.rotate_left(l)
        }
        cur = self.rotate_right(cur)
      } else if bal < -1 {
        let r = self.nodes[cur].right
        if self.node_height(self.nodes[r].right) <
          self.node_height(self.nodes[r].left) {
          let _ = self.rotate_right(r)
        }
        cur = self.rotate_left(cur)
      }
    }
    cur = self.nodes[cur].parent
  }
}

fn Beachline::find_arc_above(
  self : Beachline,
  sites : Array[Site],
  x : Double,
  ly : Double,
) -> Int {
  let mut cur = self.root
  while cur >= 0 && !self.nodes[cur].is_leaf {
    let la = self.nodes[cur].l_arc
    let ra = self.nodes[cur].r_arc
    let s1 = sites[self.nodes[la].site_idx]
    let s2 = sites[self.nodes[ra].site_idx]
    let bx = breakpoint_x(s1, s2, ly)
    if x < bx {
      cur = self.nodes[cur].left
    } else {
      cur = self.nodes[cur].right
    }
  }
  cur
}

fn check_circle_event(
  bl : Beachline,
  sites : Array[Site],
  eq : EventQueue,
  arc : Int,
  ly : Double,
) -> Unit {
  if arc < 0 {
    return
  }
  let old_ev = bl.nodes[arc].circle_event
  if old_ev >= 0 {
    eq.invalidate(old_ev)
    bl.nodes[arc].circle_event = -1
  }
  let prev = bl.nodes[arc].prev_arc
  let next = bl.nodes[arc].next_arc
  if prev < 0 || next < 0 {
    return
  }
  let s_prev = bl.nodes[prev].site_idx
  let s_cur = bl.nodes[arc].site_idx
  let s_next = bl.nodes[next].site_idx
  if s_prev == s_next {
    return
  }
  let (ok, cx, cy, bottom_y) = circle_event_circle(
    sites[s_prev],
    sites[s_cur],
    sites[s_next],
  )
  if ok && bottom_y <= ly + 1.0e-11 {
    bl.nodes[arc].circle_event = eq.push_circle(arc, bottom_y, cx, cy)
  }
}

fn make_bisector_edge(
  edges : Array[VEdge],
  sites : Array[Site],
  left_site : Int,
  right_site : Int,
  mid_x : Double,
  mid_y : Double,
  has_start : Bool,
) -> Int {
  let p1 = sites[left_site]
  let p2 = sites[right_site]
  // Normal rotated -90 deg of (p2 - p1): (p2.y - p1.y, -(p2.x - p1.x)) points downward as breakpoint moves
  let dx = p2.y - p1.y
  let dy = -(p2.x - p1.x)
  let len = (dx * dx + dy * dy).sqrt()
  let ndx = if len > 1.0e-15 { dx / len } else { 0.0 }
  let ndy = if len > 1.0e-15 { dy / len } else { -1.0 }
  let idx = edges.length()
  edges.push({
    start_x: mid_x,
    start_y: mid_y,
    end_x: 0.0,
    end_y: 0.0,
    has_start,
    has_end: false,
    left_site,
    right_site,
    dir_x: ndx,
    dir_y: ndy,
  })
  idx
}

pub fn compute_voronoi(sites : Array[Site]) -> VoronoiDiagram {
  let vertices_x : Array[Double] = []
  let vertices_y : Array[Double] = []
  let edges : Array[VEdge] = []
  if sites.length() < 2 {
    return { vertices_x, vertices_y, edges }
  }

  let eq = EventQueue::new()
  for i = 0; i < sites.length(); i = i + 1 {
    let _ = eq.push_site(i, sites[i].x, sites[i].y)
  }

  let bl = Beachline::new()

  // Pop first site
  let (has_first, _, first_ev) = eq.pop_valid()
  if !has_first {
    return { vertices_x, vertices_y, edges }
  }
  bl.root = bl.alloc_leaf(first_ev.payload)
  let top_y = first_ev.y

  while true {
    let (ok, ev_id, ev) = eq.pop_valid()
    if !ok {
      break
    }
    let ly = ev.y
    if ev.is_site {
      let s_idx = ev.payload
      let site = sites[s_idx]

      // Special case: site shares exact top y with the very first site
      if (site.y - top_y).abs() <= 1.0e-12 && bl.nodes.length() == 1 {
        let old_arc = bl.root
        let old_s = bl.nodes[old_arc].site_idx
        let new_arc = bl.alloc_leaf(s_idx)
        let mid_x = 0.5 * (sites[old_s].x + site.x)
        let e_idx = make_bisector_edge(edges, sites, old_s, s_idx, mid_x, top_y + 2000.0, true)
        let bp = bl.alloc_bp(old_arc, new_arc, e_idx)
        bl.nodes[bp].left = old_arc
        bl.nodes[bp].right = new_arc
        bl.nodes[bp].height = 2
        bl.nodes[old_arc].parent = bp
        bl.nodes[new_arc].parent = bp
        bl.nodes[old_arc].next_arc = new_arc
        bl.nodes[old_arc].right_bp = bp
        bl.nodes[new_arc].prev_arc = old_arc
        bl.nodes[new_arc].left_bp = bp
        bl.root = bp
        continue
      }

      let arc = bl.find_arc_above(sites, site.x, ly)
      if arc < 0 {
        continue
      }

      // Cancel pending circle event on split arc
      if bl.nodes[arc].circle_event >= 0 {
        eq.invalidate(bl.nodes[arc].circle_event)
        bl.nodes[arc].circle_event = -1
      }

      // Split `arc` into (arc_l [reusing arc id], arc_mid, arc_r)
      let arc_s = bl.nodes[arc].site_idx
      let arc_mid = bl.alloc_leaf(s_idx)
      let arc_r = bl.alloc_leaf(arc_s)

      // Preserve neighbor links
      let old_next = bl.nodes[arc].next_arc
      let old_right_bp = bl.nodes[arc].right_bp
      bl.nodes[arc_r].next_arc = old_next
      bl.nodes[arc_r].right_bp = old_right_bp
      if old_next >= 0 {
        bl.nodes[old_next].prev_arc = arc_r
      }
      if old_right_bp >= 0 {
        bl.nodes[old_right_bp].l_arc = arc_r
      }

      // Compute starting point on the parabola of `arc_s` at x = site.x
      let dy = sites[arc_s].y - ly
      let start_y = if dy.abs() > 1.0e-12 {
        let dx = site.x - sites[arc_s].x
        (dx * dx + sites[arc_s].y * sites[arc_s].y - ly * ly) / (2.0 * dy)
      } else {
        site.y + 1000.0
      }

      // Two opposite-directed Voronoi edges share the same bisector line
      let e_left = make_bisector_edge(edges, sites, arc_s, s_idx, site.x, start_y, true)
      let e_right = make_bisector_edge(edges, sites, s_idx, arc_s, site.x, start_y, true)

      let bp1 = bl.alloc_bp(arc, arc_mid, e_left)
      let bp2 = bl.alloc_bp(arc_mid, arc_r, e_right)

      // Link doubly-linked arcs & breakpoints
      bl.nodes[arc].next_arc = arc_mid
      bl.nodes[arc].right_bp = bp1
      bl.nodes[arc_mid].prev_arc = arc
      bl.nodes[arc_mid].next_arc = arc_r
      bl.nodes[arc_mid].left_bp = bp1
      bl.nodes[arc_mid].right_bp = bp2
      bl.nodes[arc_r].prev_arc = arc_mid
      bl.nodes[arc_r].left_bp = bp2

      // Replace `arc` in tree with bp1(arc, bp2(arc_mid, arc_r))
      let p = bl.nodes[arc].parent
      bl.replace_child(p, arc, bp1)
      bl.nodes[bp1].left = arc
      bl.nodes[bp1].right = bp2
      bl.nodes[arc].parent = bp1
      bl.nodes[bp2].parent = bp1
      bl.nodes[bp2].left = arc_mid
      bl.nodes[bp2].right = arc_r
      bl.nodes[arc_mid].parent = bp2
      bl.nodes[arc_r].parent = bp2
      bl.nodes[bp2].height = 2
      bl.nodes[bp1].height = 3
      bl.rebalance_up(p)

      check_circle_event(bl, sites, eq, arc, ly)
      check_circle_event(bl, sites, eq, arc_r, ly)
    } else {
      // Circle event: arc disappears at (ev.cx, ev.cy)
      let arc = ev.payload
      if bl.nodes[arc].circle_event != ev_id {
        continue
      }
      bl.nodes[arc].circle_event = -1
      let prev = bl.nodes[arc].prev_arc
      let next = bl.nodes[arc].next_arc
      if prev < 0 || next < 0 {
        continue
      }

      // Record Voronoi vertex
      vertices_x.push(ev.cx)
      vertices_y.push(ev.cy)

      let lbp = bl.nodes[arc].left_bp
      let rbp = bl.nodes[arc].right_bp

      // Finish the two converging edges at (ev.cx, ev.cy)
      if lbp >= 0 {
        let ei = bl.nodes[lbp].edge_idx
        if ei >= 0 {
          edges[ei].end_x = ev.cx
          edges[ei].end_y = ev.cy
          edges[ei].has_end = true
        }
      }
      if rbp >= 0 {
        let ei = bl.nodes[rbp].edge_idx
        if ei >= 0 {
          edges[ei].end_x = ev.cx
          edges[ei].end_y = ev.cy
          edges[ei].has_end = true
        }
      }

      // Start new edge for (prev, next)
      let new_edge = make_bisector_edge(
        edges,
        sites,
        bl.nodes[prev].site_idx,
        bl.nodes[next].site_idx,
        ev.cx,
        ev.cy,
        true,
      )

      // Determine which breakpoint is `arc`'s immediate parent `par` vs `other_bp`
      let par = bl.nodes[arc].parent
      let other_bp = if par == lbp { rbp } else { lbp }
      if other_bp >= 0 {
        bl.nodes[other_bp].l_arc = prev
        bl.nodes[other_bp].r_arc = next
        bl.nodes[other_bp].edge_idx = new_edge
      }

      // Unlink `arc` from doubly-linked arc list
      bl.nodes[prev].next_arc = next
      bl.nodes[prev].right_bp = other_bp
      bl.nodes[next].prev_arc = prev
      bl.nodes[next].left_bp = other_bp

      // Splice out `par` and `arc` from AVL tree: sibling replaces `par`
      let sib = if bl.nodes[par].left == arc {
        bl.nodes[par].right
      } else {
        bl.nodes[par].left
      }
      let gp = bl.nodes[par].parent
      bl.replace_child(gp, par, sib)
      bl.rebalance_up(gp)

      check_circle_event(bl, sites, eq, prev, ly)
      check_circle_event(bl, sites, eq, next, ly)
    }
  }

  // Terminate remaining open rays far outside bounding box so clipping completes them
  for i = 0; i < edges.length(); i = i + 1 {
    if !edges[i].has_end {
      edges[i].end_x = edges[i].start_x + edges[i].dir_x * 100000.0
      edges[i].end_y = edges[i].start_y + edges[i].dir_y * 100000.0
      edges[i].has_end = true
    }
  }

  { vertices_x, vertices_y, edges }
}
