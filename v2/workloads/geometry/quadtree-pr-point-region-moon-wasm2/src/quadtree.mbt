pub struct Point2 {
  id : Int
  x : Double
  y : Double
  radius : Double
}

pub struct AABB {
  cx : Double
  cy : Double
  hw : Double
  hh : Double
}

pub fn AABB::contains(self : AABB, x : Double, y : Double) -> Bool {
  x >= self.cx - self.hw &&
  x <= self.cx + self.hw &&
  y >= self.cy - self.hh &&
  y <= self.cy + self.hh
}

pub fn AABB::intersects(self : AABB, other : AABB) -> Bool {
  (self.cx - other.cx).abs() <= self.hw + other.hw &&
  (self.cy - other.cy).abs() <= self.hh + other.hh
}

pub fn AABB::intersects_circle(
  self : AABB,
  qx : Double,
  qy : Double,
  r : Double,
) -> Bool {
  let min_x = self.cx - self.hw
  let max_x = self.cx + self.hw
  let min_y = self.cy - self.hh
  let max_y = self.cy + self.hh
  let closest_x = if qx < min_x {
    min_x
  } else if qx > max_x {
    max_x
  } else {
    qx
  }
  let closest_y = if qy < min_y {
    min_y
  } else if qy > max_y {
    max_y
  } else {
    qy
  }
  let dx = qx - closest_x
  let dy = qy - closest_y
  dx * dx + dy * dy <= r * r
}

pub enum PRNode {
  Leaf(AABB, Array[Point2])
  Internal(AABB, PRNode, PRNode, PRNode, PRNode)
}

pub struct QuadTree {
  mut root : PRNode
  bucket_cap : Int
  max_depth : Int
}

pub fn QuadTree::new(
  bounds : AABB,
  bucket_cap : Int,
  max_depth : Int,
) -> QuadTree {
  { root: Leaf(bounds, []), bucket_cap, max_depth }
}

fn quadrant_box(b : AABB, q : Int) -> AABB {
  let hw = b.hw * 0.5
  let hh = b.hh * 0.5
  match q {
    0 => { cx: b.cx - hw, cy: b.cy - hh, hw, hh } // SW
    1 => { cx: b.cx + hw, cy: b.cy - hh, hw, hh } // SE
    2 => { cx: b.cx - hw, cy: b.cy + hh, hw, hh } // NW
    _ => { cx: b.cx + hw, cy: b.cy + hh, hw, hh } // NE
  }
}

fn quadrant_index(b : AABB, x : Double, y : Double) -> Int {
  let east = x >= b.cx
  let north = y >= b.cy
  match (east, north) {
    (false, false) => 0
    (true, false) => 1
    (false, true) => 2
    (true, true) => 3
  }
}

fn insert_node(
  node : PRNode,
  pt : Point2,
  depth : Int,
  bucket_cap : Int,
  max_depth : Int,
) -> PRNode {
  match node {
    Leaf(bounds, pts) => {
      if !bounds.contains(pt.x, pt.y) {
        return Leaf(bounds, pts)
      }
      if pts.length() < bucket_cap || depth >= max_depth {
        pts.push(pt)
        return Leaf(bounds, pts)
      }
      // Subdivide leaf into 4 GC-linked quadrant children
      let mut sw : PRNode = Leaf(quadrant_box(bounds, 0), [])
      let mut se : PRNode = Leaf(quadrant_box(bounds, 1), [])
      let mut nw : PRNode = Leaf(quadrant_box(bounds, 2), [])
      let mut ne : PRNode = Leaf(quadrant_box(bounds, 3), [])
      for i = 0; i < pts.length(); i = i + 1 {
        let p = pts[i]
        match quadrant_index(bounds, p.x, p.y) {
          0 => sw = insert_node(sw, p, depth + 1, bucket_cap, max_depth)
          1 => se = insert_node(se, p, depth + 1, bucket_cap, max_depth)
          2 => nw = insert_node(nw, p, depth + 1, bucket_cap, max_depth)
          _ => ne = insert_node(ne, p, depth + 1, bucket_cap, max_depth)
        }
      }
      match quadrant_index(bounds, pt.x, pt.y) {
        0 => sw = insert_node(sw, pt, depth + 1, bucket_cap, max_depth)
        1 => se = insert_node(se, pt, depth + 1, bucket_cap, max_depth)
        2 => nw = insert_node(nw, pt, depth + 1, bucket_cap, max_depth)
        _ => ne = insert_node(ne, pt, depth + 1, bucket_cap, max_depth)
      }
      Internal(bounds, sw, se, nw, ne)
    }
    Internal(bounds, sw, se, nw, ne) => {
      if !bounds.contains(pt.x, pt.y) {
        return Internal(bounds, sw, se, nw, ne)
      }
      match quadrant_index(bounds, pt.x, pt.y) {
        0 =>
          Internal(
            bounds,
            insert_node(sw, pt, depth + 1, bucket_cap, max_depth),
            se,
            nw,
            ne,
          )
        1 =>
          Internal(
            bounds,
            sw,
            insert_node(se, pt, depth + 1, bucket_cap, max_depth),
            nw,
            ne,
          )
        2 =>
          Internal(
            bounds,
            sw,
            se,
            insert_node(nw, pt, depth + 1, bucket_cap, max_depth),
            ne,
          )
        _ =>
          Internal(
            bounds,
            sw,
            se,
            nw,
            insert_node(ne, pt, depth + 1, bucket_cap, max_depth),
          )
      }
    }
  }
}

pub fn QuadTree::insert(self : QuadTree, pt : Point2) -> Unit {
  self.root = insert_node(self.root, pt, 0, self.bucket_cap, self.max_depth)
}

fn collect_if_small(node : PRNode, out : Array[Point2], limit : Int) -> Bool {
  match node {
    Leaf(_, pts) => {
      if out.length() + pts.length() > limit {
        return false
      }
      for i = 0; i < pts.length(); i = i + 1 {
        out.push(pts[i])
      }
      true
    }
    Internal(_, sw, se, nw, ne) =>
      collect_if_small(sw, out, limit) &&
      collect_if_small(se, out, limit) &&
      collect_if_small(nw, out, limit) &&
      collect_if_small(ne, out, limit)
  }
}

fn remove_node(
  node : PRNode,
  id : Int,
  x : Double,
  y : Double,
  bucket_cap : Int,
) -> (PRNode, Bool) {
  match node {
    Leaf(bounds, pts) => {
      let mut found = -1
      for i = 0; i < pts.length(); i = i + 1 {
        if pts[i].id == id {
          found = i
          break
        }
      }
      if found < 0 {
        return (Leaf(bounds, pts), false)
      }
      let next_pts : Array[Point2] = []
      for i = 0; i < pts.length(); i = i + 1 {
        if i != found {
          next_pts.push(pts[i])
        }
      }
      (Leaf(bounds, next_pts), true)
    }
    Internal(bounds, sw, se, nw, ne) => {
      if !bounds.contains(x, y) {
        return (Internal(bounds, sw, se, nw, ne), false)
      }
      let (ns, nw_node, ne_node, se_node, removed) = match
        quadrant_index(bounds, x, y) {
        0 => {
          let (c, ok) = remove_node(sw, id, x, y, bucket_cap)
          (c, nw, ne, se, ok)
        }
        1 => {
          let (c, ok) = remove_node(se, id, x, y, bucket_cap)
          (sw, nw, ne, c, ok)
        }
        2 => {
          let (c, ok) = remove_node(nw, id, x, y, bucket_cap)
          (sw, c, ne, se, ok)
        }
        _ => {
          let (c, ok) = remove_node(ne, id, x, y, bucket_cap)
          (sw, nw, c, se, ok)
        }
      }
      if !removed {
        return (Internal(bounds, sw, se, nw, ne), false)
      }
      let merged = Internal(bounds, ns, se_node, nw_node, ne_node)
      let collapsed : Array[Point2] = []
      if collect_if_small(merged, collapsed, bucket_cap / 2) {
        (Leaf(bounds, collapsed), true)
      } else {
        (merged, true)
      }
    }
  }
}

pub fn QuadTree::remove(
  self : QuadTree,
  id : Int,
  x : Double,
  y : Double,
) -> Bool {
  let (next_root, ok) = remove_node(self.root, id, x, y, self.bucket_cap)
  self.root = next_root
  ok
}

fn query_range_node(
  node : PRNode,
  rect : AABB,
  out : Array[Point2],
) -> Unit {
  match node {
    Leaf(bounds, pts) => {
      if !bounds.intersects(rect) {
        return
      }
      for i = 0; i < pts.length(); i = i + 1 {
        let p = pts[i]
        if rect.contains(p.x, p.y) {
          out.push(p)
        }
      }
    }
    Internal(bounds, sw, se, nw, ne) => {
      if !bounds.intersects(rect) {
        return
      }
      query_range_node(sw, rect, out)
      query_range_node(se, rect, out)
      query_range_node(nw, rect, out)
      query_range_node(ne, rect, out)
    }
  }
}

pub fn QuadTree::query_range(self : QuadTree, rect : AABB) -> Array[Point2] {
  let out : Array[Point2] = []
  query_range_node(self.root, rect, out)
  out
}

fn query_collisions_node(
  node : PRNode,
  qx : Double,
  qy : Double,
  qr : Double,
  max_entity_r : Double,
  hits : Array[Int],
) -> Unit {
  let search_r = qr + max_entity_r
  match node {
    Leaf(bounds, pts) => {
      if !bounds.intersects_circle(qx, qy, search_r) {
        return
      }
      for i = 0; i < pts.length(); i = i + 1 {
        let p = pts[i]
        let dx = p.x - qx
        let dy = p.y - qy
        let sum_r = qr + p.radius
        if dx * dx + dy * dy <= sum_r * sum_r {
          hits.push(p.id)
        }
      }
    }
    Internal(bounds, sw, se, nw, ne) => {
      if !bounds.intersects_circle(qx, qy, search_r) {
        return
      }
      query_collisions_node(sw, qx, qy, qr, max_entity_r, hits)
      query_collisions_node(se, qx, qy, qr, max_entity_r, hits)
      query_collisions_node(nw, qx, qy, qr, max_entity_r, hits)
      query_collisions_node(ne, qx, qy, qr, max_entity_r, hits)
    }
  }
}

pub fn QuadTree::query_collisions(
  self : QuadTree,
  qx : Double,
  qy : Double,
  qr : Double,
  max_entity_r : Double,
) -> Array[Int] {
  let hits : Array[Int] = []
  query_collisions_node(self.root, qx, qy, qr, max_entity_r, hits)
  hits
}

pub fn QuadTree::stats(self : QuadTree) -> (Int, Int, Int) {
  fn walk(node : PRNode, depth : Int) -> (Int, Int, Int) {
    match node {
      Leaf(_, pts) => (1, pts.length(), depth)
      Internal(_, sw, se, nw, ne) => {
        let (n0, p0, d0) = walk(sw, depth + 1)
        let (n1, p1, d1) = walk(se, depth + 1)
        let (n2, p2, d2) = walk(nw, depth + 1)
        let (n3, p3, d3) = walk(ne, depth + 1)
        let md01 = if d0 > d1 { d0 } else { d1 }
        let md23 = if d2 > d3 { d2 } else { d3 }
        let md = if md01 > md23 { md01 } else { md23 }
        (1 + n0 + n1 + n2 + n3, p0 + p1 + p2 + p3, md)
      }
    }
  }
  walk(self.root, 0)
}
