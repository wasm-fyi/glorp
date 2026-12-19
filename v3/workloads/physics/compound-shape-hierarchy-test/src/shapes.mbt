pub struct Tri {
  a : Vec3
  b : Vec3
  c : Vec3
}

pub enum TriBvh {
  TriLeaf(Aabb, Array[Tri])
  TriBranch(Aabb, TriBvh, TriBvh)
}

pub struct ConvexHullShape {
  verts : Array[Vec3]
  local_aabb : Aabb
}

pub struct MeshShape {
  tris : Array[Tri]
  bvh : TriBvh
  local_aabb : Aabb
}

pub enum ChildBvh {
  ChildEmpty
  ChildLeaf(Aabb, Int)
  ChildBranch(Aabb, ChildBvh, ChildBvh)
}

pub struct CompoundData {
  children : Array[CompoundNode]
  mut bvh : ChildBvh
}

pub enum ShapeVariant {
  Sphere(Double)
  Capsule(Double, Double)   // (half_height along Y, radius)
  BoxShape(Vec3)            // half_extents
  Hull(ConvexHullShape)
  Mesh(MeshShape)
  Compound(CompoundData)
}

pub struct CompoundNode {
  mut local_xf : RigidTransform
  mut cached_world_xf : RigidTransform
  mut cached_world_aabb : Aabb
  mut cache_epoch : Int
  material_id : Int
  shape : ShapeVariant
}

pub fn make_convex_hull(verts : Array[Vec3]) -> ShapeVariant {
  let mut mn = verts[0]
  let mut mx = verts[0]
  for i = 1; i < verts.length(); i = i + 1 {
    let v = verts[i]
    mn = Vec3::new(min_d(mn.x, v.x), min_d(mn.y, v.y), min_d(mn.z, v.z))
    mx = Vec3::new(max_d(mx.x, v.x), max_d(mx.y, v.y), max_d(mx.z, v.z))
  }
  Hull({ verts, local_aabb: Aabb::new(mn, mx) })
}

fn tri_aabb(t : Tri) -> Aabb {
  let mn = Vec3::new(
    min_d(t.a.x, min_d(t.b.x, t.c.x)),
    min_d(t.a.y, min_d(t.b.y, t.c.y)),
    min_d(t.a.z, min_d(t.b.z, t.c.z)),
  )
  let mx = Vec3::new(
    max_d(t.a.x, max_d(t.b.x, t.c.x)),
    max_d(t.a.y, max_d(t.b.y, t.c.y)),
    max_d(t.a.z, max_d(t.b.z, t.c.z)),
  )
  Aabb::new(mn, mx)
}

fn build_tri_bvh(tris : Array[Tri]) -> TriBvh {
  let mut bounds = Aabb::empty()
  for i = 0; i < tris.length(); i = i + 1 {
    bounds = bounds.merge(tri_aabb(tris[i]))
  }
  if tris.length() <= 4 {
    return TriLeaf(bounds, tris)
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
  let left : Array[Tri] = []
  let right : Array[Tri] = []
  for i = 0; i < tris.length(); i = i + 1 {
    let t = tris[i]
    let c = t.a.add(t.b).add(t.c).scale(1.0 / 3.0)
    let v = if axis == 0 { c.x } else if axis == 1 { c.y } else { c.z }
    if v < mid_coord {
      left.push(t)
    } else {
      right.push(t)
    }
  }
  if left.is_empty() || right.is_empty() {
    let half = tris.length() / 2
    let l2 : Array[Tri] = []
    let r2 : Array[Tri] = []
    for i = 0; i < tris.length(); i = i + 1 {
      if i < half { l2.push(tris[i]) } else { r2.push(tris[i]) }
    }
    return TriBranch(bounds, build_tri_bvh(l2), build_tri_bvh(r2))
  }
  TriBranch(bounds, build_tri_bvh(left), build_tri_bvh(right))
}

pub fn make_mesh_shape(tris : Array[Tri]) -> ShapeVariant {
  let mut bounds = Aabb::empty()
  for i = 0; i < tris.length(); i = i + 1 {
    bounds = bounds.merge(tri_aabb(tris[i]))
  }
  let bvh = build_tri_bvh(tris)
  Mesh({ tris, bvh, local_aabb: bounds })
}

pub fn ShapeVariant::local_aabb(self : ShapeVariant) -> Aabb {
  match self {
    Sphere(r) => Aabb::new(Vec3::new(-r, -r, -r), Vec3::new(r, r, r))
    Capsule(hh, r) => Aabb::new(Vec3::new(-r, -(hh + r), -r), Vec3::new(r, hh + r, r))
    BoxShape(e) => Aabb::new(e.scale(-1.0), e)
    Hull(h) => h.local_aabb
    Mesh(m) => m.local_aabb
    Compound(c) => child_bvh_aabb(c.bvh)
  }
}

pub fn child_bvh_aabb(node : ChildBvh) -> Aabb {
  match node {
    ChildEmpty => Aabb::empty()
    ChildLeaf(b, _) => b
    ChildBranch(b, _, _) => b
  }
}

pub fn CompoundNode::new(local_xf : RigidTransform, material_id : Int, shape : ShapeVariant) -> CompoundNode {
  let la = shape.local_aabb()
  {
    local_xf,
    cached_world_xf: local_xf,
    cached_world_aabb: la.transform(local_xf),
    cache_epoch: -1,
    material_id,
    shape,
  }
}
