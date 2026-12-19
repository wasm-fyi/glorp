///| GC-allocated Thibault-Naylor 3D BSP-tree node
pub struct BspNode {
  mut plane : Plane?
  mut polygons : Array[Polygon]
  mut front : BspNode?
  mut back : BspNode?
}

///|
pub fn BspNode::empty() -> BspNode {
  { plane: None, polygons: [], front: None, back: None }
}

///| Deep clone a BSP tree (pure functional CSG without mutating inputs)
pub fn BspNode::clone(self : BspNode) -> BspNode {
  let polys_copy : Array[Polygon] = self.polygons.copy()
  let f_copy = match self.front {
    Some(f) => Some(f.clone())
    None => None
  }
  let b_copy = match self.back {
    Some(b) => Some(b.clone())
    None => None
  }
  { plane: self.plane, polygons: polys_copy, front: f_copy, back: b_copy }
}

///| Choose a balanced splitting plane index among up to 8 candidates to keep tree depth O(log n)
fn pick_splitter_index(polys : Array[Polygon]) -> Int {
  let n = polys.length()
  if n <= 4 {
    return 0
  }
  let step = if n > 8 { n / 8 } else { 1 }
  let mut best_idx = 0
  let mut best_score = 1000000000
  let mut ci = 0
  while ci < n {
    let pl = polys[ci].plane
    let mut fc = 0
    let mut bc = 0
    let mut sc = 0
    let check_step = if n > 32 { n / 32 } else { 1 }
    let mut j = 0
    while j < n {
      let cls = classify_polygon(pl, polys[j])
      if cls == cls_front {
        fc = fc + 1
      } else if cls == cls_back {
        bc = bc + 1
      } else if cls == cls_spanning {
        sc = sc + 1
      }
      j = j + check_step
    }
    let diff = if fc > bc { fc - bc } else { bc - fc }
    let score = sc * 4 + diff
    if score < best_score {
      best_score = score
      best_idx = ci
    }
    ci = ci + step
  }
  best_idx
}

///| Build a BSP tree from a list of convex polygons
pub fn BspNode::build(self : BspNode, polys : Array[Polygon]) -> Unit {
  if polys.length() == 0 {
    return
  }
  let split_plane = match self.plane {
    Some(pl) => pl
    None => {
      let idx = pick_splitter_index(polys)
      let pl = polys[idx].plane
      self.plane = Some(pl)
      pl
    }
  }
  let front_list : Array[Polygon] = []
  let back_list : Array[Polygon] = []
  for i = 0; i < polys.length(); i = i + 1 {
    split_polygon(
      split_plane,
      polys[i],
      self.polygons,
      self.polygons,
      front_list,
      back_list,
    )
  }
  if front_list.length() > 0 {
    let fnode = match self.front {
      Some(f) => f
      None => {
        let f = BspNode::empty()
        self.front = Some(f)
        f
      }
    }
    fnode.build(front_list)
  }
  if back_list.length() > 0 {
    let bnode = match self.back {
      Some(b) => b
      None => {
        let b = BspNode::empty()
        self.back = Some(b)
        b
      }
    }
    bnode.build(back_list)
  }
}

///| Invert solid/empty space inside the BSP tree
pub fn BspNode::invert(self : BspNode) -> Unit {
  for i = 0; i < self.polygons.length(); i = i + 1 {
    self.polygons[i] = self.polygons[i].flip()
  }
  match self.plane {
    Some(pl) => self.plane = Some(pl.flip())
    None => ()
  }
  match self.front {
    Some(f) => f.invert()
    None => ()
  }
  match self.back {
    Some(b) => b.invert()
    None => ()
  }
  let tmp = self.front
  self.front = self.back
  self.back = tmp
}

///| Recursively filter & clip `polys` against this BSP tree, discarding polygons inside solid
pub fn BspNode::clip_polygons(self : BspNode, polys : Array[Polygon]) -> Array[Polygon] {
  match self.plane {
    None => polys.copy()
    Some(pl) => {
      let mut front_list : Array[Polygon] = []
      let mut back_list : Array[Polygon] = []
      for i = 0; i < polys.length(); i = i + 1 {
        split_polygon(pl, polys[i], front_list, back_list, front_list, back_list)
      }
      front_list = match self.front {
        Some(f) => if front_list.length() > 0 { f.clip_polygons(front_list) } else { [] }
        None => front_list
      }
      back_list = match self.back {
        Some(b) => if back_list.length() > 0 { b.clip_polygons(back_list) } else { [] }
        None => []
      }
      for i = 0; i < back_list.length(); i = i + 1 {
        front_list.push(back_list[i])
      }
      front_list
    }
  }
}

///| Remove all polygons in `self` that lie inside `bsp`
pub fn BspNode::clip_to(self : BspNode, bsp : BspNode) -> Unit {
  self.polygons = bsp.clip_polygons(self.polygons)
  match self.front {
    Some(f) => f.clip_to(bsp)
    None => ()
  }
  match self.back {
    Some(b) => b.clip_to(bsp)
    None => ()
  }
}

///| Collect all polygons stored in this BSP tree
pub fn BspNode::all_polygons(self : BspNode) -> Array[Polygon] {
  let out : Array[Polygon] = self.polygons.copy()
  match self.front {
    Some(f) => {
      let fp = f.all_polygons()
      for i = 0; i < fp.length(); i = i + 1 {
        out.push(fp[i])
      }
    }
    None => ()
  }
  match self.back {
    Some(b) => {
      let bp = b.all_polygons()
      for i = 0; i < bp.length(); i = i + 1 {
        out.push(bp[i])
      }
    }
    None => ()
  }
  out
}

///| CSG Solid wrapper
pub struct CsgSolid {
  polygons : Array[Polygon]
}

///|
pub fn CsgSolid::from_polygons(polygons : Array[Polygon]) -> CsgSolid {
  { polygons, }
}

///| CSG Union: A | B
pub fn CsgSolid::union(self : CsgSolid, other : CsgSolid) -> CsgSolid {
  let a = BspNode::empty()
  a.build(self.polygons)
  let b = BspNode::empty()
  b.build(other.polygons)
  a.clip_to(b)
  b.clip_to(a)
  b.invert()
  b.clip_to(a)
  b.invert()
  a.build(b.all_polygons())
  { polygons: a.all_polygons() }
}

///| CSG Difference: A \ B
pub fn CsgSolid::subtract(self : CsgSolid, other : CsgSolid) -> CsgSolid {
  let a = BspNode::empty()
  a.build(self.polygons)
  let b = BspNode::empty()
  b.build(other.polygons)
  a.invert()
  a.clip_to(b)
  b.clip_to(a)
  b.invert()
  b.clip_to(a)
  b.invert()
  a.build(b.all_polygons())
  a.invert()
  { polygons: a.all_polygons() }
}

///| CSG Intersection: A & B
pub fn CsgSolid::intersect(self : CsgSolid, other : CsgSolid) -> CsgSolid {
  let a = BspNode::empty()
  a.build(self.polygons)
  let b = BspNode::empty()
  b.build(other.polygons)
  a.invert()
  b.clip_to(a)
  b.invert()
  a.clip_to(b)
  b.clip_to(a)
  a.build(b.all_polygons())
  a.invert()
  { polygons: a.all_polygons() }
}
