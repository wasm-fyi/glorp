fn build_child_bvh_from_indices(children : Array[CompoundNode], ids : Array[Int]) -> ChildBvh {
  if ids.is_empty() {
    return ChildEmpty
  }
  if ids.length() == 1 {
    let idx = ids[0]
    return ChildLeaf(children[idx].cached_world_aabb, idx)
  }
  let mut bounds = Aabb::empty()
  for i = 0; i < ids.length(); i = i + 1 {
    bounds = bounds.merge(children[ids[i]].cached_world_aabb)
  }
  let ext = bounds.max.sub(bounds.min)
  let axis = if ext.x >= ext.y && ext.x >= ext.z { 0 } else if ext.y >= ext.z { 1 } else { 2 }
  let mid_coord = if axis == 0 {
    0.5 * (bounds.min.x + bounds.max.x)
  } else if axis == 1 {
    0.5 * (bounds.min.y + bounds.max.y)
  } else {
    0.5 * (bounds.min.z + bounds.max.z)
  }
  let left : Array[Int] = []
  let right : Array[Int] = []
  for i = 0; i < ids.length(); i = i + 1 {
    let id = ids[i]
    let b = children[id].cached_world_aabb
    let c = b.min.add(b.max).scale(0.5)
    let v = if axis == 0 { c.x } else if axis == 1 { c.y } else { c.z }
    if v < mid_coord { left.push(id) } else { right.push(id) }
  }
  if left.is_empty() || right.is_empty() {
    let half = ids.length() / 2
    let l2 : Array[Int] = []
    let r2 : Array[Int] = []
    for i = 0; i < ids.length(); i = i + 1 {
      if i < half { l2.push(ids[i]) } else { r2.push(ids[i]) }
    }
    let lb = build_child_bvh_from_indices(children, l2)
    let rb = build_child_bvh_from_indices(children, r2)
    return ChildBranch(child_bvh_aabb(lb).merge(child_bvh_aabb(rb)), lb, rb)
  }
  let lb = build_child_bvh_from_indices(children, left)
  let rb = build_child_bvh_from_indices(children, right)
  ChildBranch(child_bvh_aabb(lb).merge(child_bvh_aabb(rb)), lb, rb)
}

pub fn make_compound_shape(children : Array[CompoundNode]) -> ShapeVariant {
  let ids : Array[Int] = []
  for i = 0; i < children.length(); i = i + 1 {
    ids.push(i)
  }
  let bvh = build_child_bvh_from_indices(children, ids)
  Compound({ children, bvh })
}

pub fn sync_transform_cache(node : CompoundNode, parent_xf : RigidTransform, epoch : Int) -> Aabb {
  let world_xf = parent_xf.compose(node.local_xf)
  node.cached_world_xf = world_xf
  node.cache_epoch = epoch
  match node.shape {
    Compound(comp) => {
      let ids : Array[Int] = []
      for i = 0; i < comp.children.length(); i = i + 1 {
        let _ = sync_transform_cache(comp.children[i], world_xf, epoch)
        ids.push(i)
      }
      comp.bvh = build_child_bvh_from_indices(comp.children, ids)
      let wb = child_bvh_aabb(comp.bvh)
      node.cached_world_aabb = wb
      wb
    }
    _ => {
      let wb = node.shape.local_aabb().transform(world_xf)
      node.cached_world_aabb = wb
      wb
    }
  }
}

// Typed-function-reference dispatch table for leaf shape queries
pub struct ShapeDispatch {
  support_fn : (ShapeVariant, Vec3) -> Vec3
  closest_local_fn : (ShapeVariant, Vec3) -> (Vec3, Vec3)
  ray_local_fn : (ShapeVariant, Vec3, Vec3, Double) -> (Bool, Double, Vec3)
}

pub fn support_local(shape : ShapeVariant, dir : Vec3) -> Vec3 {
  match shape {
    Sphere(r) => dir.normalized().scale(r)
    Capsule(hh, r) => {
      let d = dir.normalized()
      let cy = if d.y >= 0.0 { hh } else { -hh }
      Vec3::new(0.0, cy, 0.0).add(d.scale(r))
    }
    BoxShape(e) => {
      Vec3::new(
        if dir.x >= 0.0 { e.x } else { -e.x },
        if dir.y >= 0.0 { e.y } else { -e.y },
        if dir.z >= 0.0 { e.z } else { -e.z },
      )
    }
    Hull(h) => {
      let mut best = h.verts[0]
      let mut best_d = best.dot(dir)
      for i = 1; i < h.verts.length(); i = i + 1 {
        let d = h.verts[i].dot(dir)
        if d > best_d {
          best_d = d
          best = h.verts[i]
        }
      }
      best
    }
    Mesh(m) => {
      let mut best = m.tris[0].a
      let mut best_d = best.dot(dir)
      for i = 0; i < m.tris.length(); i = i + 1 {
        let t = m.tris[i]
        let da = t.a.dot(dir)
        if da > best_d { best_d = da; best = t.a }
        let db = t.b.dot(dir)
        if db > best_d { best_d = db; best = t.b }
        let dc = t.c.dot(dir)
        if dc > best_d { best_d = dc; best = t.c }
      }
      best
    }
    Compound(_) => Vec3::zero()
  }
}
