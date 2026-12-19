pub struct BBox3 {
  min_x : Double
  min_y : Double
  min_z : Double
  max_x : Double
  max_y : Double
  max_z : Double
}

pub fn BBox3::from_triangle(a : Vec3, b : Vec3, c : Vec3) -> BBox3 {
  let min_x = if a.x < b.x {
    if a.x < c.x { a.x } else { c.x }
  } else if b.x < c.x {
    b.x
  } else {
    c.x
  }
  let min_y = if a.y < b.y {
    if a.y < c.y { a.y } else { c.y }
  } else if b.y < c.y {
    b.y
  } else {
    c.y
  }
  let min_z = if a.z < b.z {
    if a.z < c.z { a.z } else { c.z }
  } else if b.z < c.z {
    b.z
  } else {
    c.z
  }
  let max_x = if a.x > b.x {
    if a.x > c.x { a.x } else { c.x }
  } else if b.x > c.x {
    b.x
  } else {
    c.x
  }
  let max_y = if a.y > b.y {
    if a.y > c.y { a.y } else { c.y }
  } else if b.y > c.y {
    b.y
  } else {
    c.y
  }
  let max_z = if a.z > b.z {
    if a.z > c.z { a.z } else { c.z }
  } else if b.z > c.z {
    b.z
  } else {
    c.z
  }
  { min_x, min_y, min_z, max_x, max_y, max_z }
}

pub fn BBox3::union(self : BBox3, o : BBox3) -> BBox3 {
  {
    min_x: if self.min_x < o.min_x { self.min_x } else { o.min_x },
    min_y: if self.min_y < o.min_y { self.min_y } else { o.min_y },
    min_z: if self.min_z < o.min_z { self.min_z } else { o.min_z },
    max_x: if self.max_x > o.max_x { self.max_x } else { o.max_x },
    max_y: if self.max_y > o.max_y { self.max_y } else { o.max_y },
    max_z: if self.max_z > o.max_z { self.max_z } else { o.max_z },
  }
}

pub fn BBox3::dist2(self : BBox3, p : Vec3) -> Double {
  let dx = if p.x < self.min_x {
    self.min_x - p.x
  } else if p.x > self.max_x {
    p.x - self.max_x
  } else {
    0.0
  }
  let dy = if p.y < self.min_y {
    self.min_y - p.y
  } else if p.y > self.max_y {
    p.y - self.max_y
  } else {
    0.0
  }
  let dz = if p.z < self.min_z {
    self.min_z - p.z
  } else if p.z > self.max_z {
    p.z - self.max_z
  } else {
    0.0
  }
  dx * dx + dy * dy + dz * dz
}

pub struct RefTri {
  a : Vec3
  b : Vec3
  c : Vec3
  bbox : BBox3
  centroid : Vec3
}

pub enum BvhNode {
  Leaf(BBox3, Array[RefTri])
  Internal(BBox3, BvhNode, BvhNode)
}

fn build_bvh_slice(tris : Array[RefTri]) -> BvhNode {
  let mut box_all = tris[0].bbox
  for i = 1; i < tris.length(); i = i + 1 {
    box_all = box_all.union(tris[i].bbox)
  }
  if tris.length() <= 6 {
    return Leaf(box_all, tris)
  }
  let sx = box_all.max_x - box_all.min_x
  let sy = box_all.max_y - box_all.min_y
  let sz = box_all.max_z - box_all.min_z
  let axis = if sx >= sy && sx >= sz {
    0
  } else if sy >= sz {
    1
  } else {
    2
  }
  let mid = match axis {
    0 => 0.5 * (box_all.min_x + box_all.max_x)
    1 => 0.5 * (box_all.min_y + box_all.max_y)
    _ => 0.5 * (box_all.min_z + box_all.max_z)
  }
  let left : Array[RefTri] = []
  let right : Array[RefTri] = []
  for i = 0; i < tris.length(); i = i + 1 {
    let t = tris[i]
    let c = match axis {
      0 => t.centroid.x
      1 => t.centroid.y
      _ => t.centroid.z
    }
    if c < mid {
      left.push(t)
    } else {
      right.push(t)
    }
  }
  if left.length() == 0 || right.length() == 0 {
    left.clear()
    right.clear()
    let half = tris.length() / 2
    for i = 0; i < tris.length(); i = i + 1 {
      if i < half {
        left.push(tris[i])
      } else {
        right.push(tris[i])
      }
    }
  }
  Internal(box_all, build_bvh_slice(left), build_bvh_slice(right))
}

pub fn build_surface_bvh(
  positions : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> BvhNode {
  let refs : Array[RefTri] = []
  for i = 0; i < tris.length(); i = i + 1 {
    let (ia, ib, ic) = tris[i]
    let a = positions[ia]
    let b = positions[ib]
    let c = positions[ic]
    let bbox = BBox3::from_triangle(a, b, c)
    let centroid = a.add(b).add(c).scale(1.0 / 3.0)
    refs.push({ a, b, c, bbox, centroid })
  }
  build_bvh_slice(refs)
}

fn node_bbox(n : BvhNode) -> BBox3 {
  match n {
    Leaf(b, _) => b
    Internal(b, _, _) => b
  }
}

pub fn BvhNode::project(self : BvhNode, p : Vec3) -> Vec3 {
  let best_pt : Ref[Vec3] = { val: p }
  let best_d2 : Ref[Double] = { val: 1.0e30 }

  fn search(node : BvhNode) -> Unit {
    match node {
      Leaf(b, tris) => {
        if b.dist2(p) >= best_d2.val {
          return
        }
        for i = 0; i < tris.length(); i = i + 1 {
          let t = tris[i]
          let q = closest_point_on_triangle(p, t.a, t.b, t.c)
          let d2 = p.dist2(q)
          if d2 < best_d2.val {
            best_d2.val = d2
            best_pt.val = q
          }
        }
      }
      Internal(b, l, r) => {
        if b.dist2(p) >= best_d2.val {
          return
        }
        let dl = node_bbox(l).dist2(p)
        let dr = node_bbox(r).dist2(p)
        if dl < dr {
          if dl < best_d2.val {
            search(l)
          }
          if dr < best_d2.val {
            search(r)
          }
        } else {
          if dr < best_d2.val {
            search(r)
          }
          if dl < best_d2.val {
            search(l)
          }
        }
      }
    }
  }

  search(self)
  best_pt.val
}
