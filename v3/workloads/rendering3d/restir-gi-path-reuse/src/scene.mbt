pub struct Aabb {
  bmin : Vec3
  bmax : Vec3
}

pub fn Aabb::empty() -> Aabb {
  { bmin: Vec3::splat(1.0e30), bmax: Vec3::splat(-1.0e30) }
}

pub fn Aabb::grow_pt(self : Aabb, p : Vec3) -> Aabb {
  { bmin: self.bmin.min_v(p), bmax: self.bmax.max_v(p) }
}

pub fn Aabb::union(self : Aabb, o : Aabb) -> Aabb {
  { bmin: self.bmin.min_v(o.bmin), bmax: self.bmax.max_v(o.bmax) }
}

pub fn Aabb::center(self : Aabb) -> Vec3 {
  self.bmin.add(self.bmax).scale(0.5)
}

pub struct Material {
  albedo : Vec3
  emission : Vec3
  roughness : Double
  specular_prob : Double
}

pub enum PrimShape {
  Triangle(Vec3, Vec3, Vec3, Vec3) // v0, e1, e2, normal
  Sphere(Vec3, Double)             // center, radius
}

pub struct Primitive {
  shape : PrimShape
  bounds : Aabb
  centroid : Vec3
  mat_id : Int
}

pub fn Primitive::tri(v0 : Vec3, v1 : Vec3, v2 : Vec3, mat_id : Int) -> Primitive {
  let e1 = v1.sub(v0)
  let e2 = v2.sub(v0)
  let n = e1.cross(e2).norm()
  let bmin = v0.min_v(v1).min_v(v2)
  let bmax = v0.max_v(v1).max_v(v2)
  let centroid = v0.add(v1).add(v2).scale(1.0 / 3.0)
  {
    shape: Triangle(v0, e1, e2, n),
    bounds: { bmin, bmax },
    centroid,
    mat_id,
  }
}

pub fn Primitive::sphere(center : Vec3, radius : Double, mat_id : Int) -> Primitive {
  let r = Vec3::splat(radius)
  {
    shape: Sphere(center, radius),
    bounds: { bmin: center.sub(r), bmax: center.add(r) },
    centroid: center,
    mat_id,
  }
}

/// WasmGC algebraic BVH tree.
pub enum BvhNode {
  Leaf(Aabb, Array[Primitive])
  Internal(Aabb, BvhNode, BvhNode)
}

pub fn BvhNode::bounds(self : BvhNode) -> Aabb {
  match self {
    Leaf(b, _) => b
    Internal(b, _, _) => b
  }
}

pub fn build_bvh(prims : Array[Primitive], depth : Int) -> BvhNode {
  let mut bounds = Aabb::empty()
  let mut cbounds = Aabb::empty()
  for i = 0; i < prims.length(); i = i + 1 {
    bounds = bounds.union(prims[i].bounds)
    cbounds = cbounds.grow_pt(prims[i].centroid)
  }
  if prims.length() <= 4 || depth >= 16 {
    return Leaf(bounds, prims)
  }

  let ext = cbounds.bmax.sub(cbounds.bmin)
  let axis = if ext.x >= ext.y && ext.x >= ext.z {
    0
  } else if ext.y >= ext.z {
    1
  } else {
    2
  }
  let mid = match axis {
    0 => 0.5 * (cbounds.bmin.x + cbounds.bmax.x)
    1 => 0.5 * (cbounds.bmin.y + cbounds.bmax.y)
    _ => 0.5 * (cbounds.bmin.z + cbounds.bmax.z)
  }

  let left : Array[Primitive] = []
  let right : Array[Primitive] = []
  for i = 0; i < prims.length(); i = i + 1 {
    let p = prims[i]
    let c = match axis {
      0 => p.centroid.x
      1 => p.centroid.y
      _ => p.centroid.z
    }
    if c < mid {
      left.push(p)
    } else {
      right.push(p)
    }
  }

  if left.length() == 0 || right.length() == 0 {
    let half = prims.length() / 2
    let l2 : Array[Primitive] = []
    let r2 : Array[Primitive] = []
    for i = 0; i < prims.length(); i = i + 1 {
      if i < half {
        l2.push(prims[i])
      } else {
        r2.push(prims[i])
      }
    }
    return Internal(bounds, build_bvh(l2, depth + 1), build_bvh(r2, depth + 1))
  }

  Internal(bounds, build_bvh(left, depth + 1), build_bvh(right, depth + 1))
}

pub struct AreaLight {
  origin : Vec3
  edge_u : Vec3
  edge_v : Vec3
  normal : Vec3
  area : Double
  emission : Vec3
}

pub fn AreaLight::new(center : Vec3, edge_u : Vec3, edge_v : Vec3, emission : Vec3) -> AreaLight {
  let cr = edge_u.cross(edge_v)
  let area = max_d(cr.len(), 1.0e-6)
  let normal = cr.scale(1.0 / area)
  let origin = center.sub(edge_u.add(edge_v).scale(0.5))
  { origin, edge_u, edge_v, normal, area, emission }
}

pub fn AreaLight::sample(self : AreaLight, u : Double, v : Double) -> (Vec3, Vec3, Double) {
  let pos = self.origin.add(self.edge_u.scale(u)).add(self.edge_v.scale(v))
  (pos, self.normal, 1.0 / self.area)
}

pub struct Scene {
  materials : Array[Material]
  lights : Array[AreaLight]
  bvh : BvhNode
}

fn push_quad(prims : Array[Primitive], a : Vec3, b : Vec3, c : Vec3, d : Vec3, mat : Int) -> Unit {
  prims.push(Primitive::tri(a, b, c, mat))
  prims.push(Primitive::tri(a, c, d, mat))
}

fn push_rotated_box(
  prims : Array[Primitive],
  center : Vec3,
  half : Vec3,
  yaw : Double,
  mat : Int,
) -> Unit {
  let cy = cos_d(yaw)
  let sy = sin_d(yaw)
  let xform = fn(lx : Double, ly : Double, lz : Double) -> Vec3 {
    Vec3::new(
      center.x + lx * cy + lz * sy,
      center.y + ly,
      center.z - lx * sy + lz * cy,
    )
  }
  let p0 = xform(-half.x, -half.y, -half.z)
  let p1 = xform(half.x, -half.y, -half.z)
  let p2 = xform(half.x, half.y, -half.z)
  let p3 = xform(-half.x, half.y, -half.z)
  let p4 = xform(-half.x, -half.y, half.z)
  let p5 = xform(half.x, -half.y, half.z)
  let p6 = xform(half.x, half.y, half.z)
  let p7 = xform(-half.x, half.y, half.z)
  push_quad(prims, p4, p5, p6, p7, mat)
  push_quad(prims, p1, p0, p3, p2, mat)
  push_quad(prims, p5, p1, p2, p6, mat)
  push_quad(prims, p0, p4, p7, p3, mat)
  push_quad(prims, p7, p6, p2, p3, mat)
  push_quad(prims, p0, p1, p5, p4, mat)
}

pub fn Scene::build(frame : Int) -> Scene {
  let t = frame.to_double() * 0.25
  let materials : Array[Material] = [
    // 0: Warm matte white plaster (floor, ceiling, back wall)
    { albedo: Vec3::new(0.76, 0.74, 0.70), emission: Vec3::zero(), roughness: 0.9, specular_prob: 0.0 },
    // 1: Rich crimson left wall (strong GI red color bleeding)
    { albedo: Vec3::new(0.82, 0.12, 0.10), emission: Vec3::zero(), roughness: 0.9, specular_prob: 0.0 },
    // 2: Vivid emerald right wall (strong GI green color bleeding)
    { albedo: Vec3::new(0.12, 0.74, 0.22), emission: Vec3::zero(), roughness: 0.9, specular_prob: 0.0 },
    // 3: Cobalt glossy box
    { albedo: Vec3::new(0.22, 0.44, 0.88), emission: Vec3::zero(), roughness: 0.35, specular_prob: 0.25 },
    // 4: Warm amber clay box
    { albedo: Vec3::new(0.85, 0.62, 0.24), emission: Vec3::zero(), roughness: 0.55, specular_prob: 0.15 },
    // 5: Glossy ivory sphere
    { albedo: Vec3::new(0.88, 0.86, 0.82), emission: Vec3::zero(), roughness: 0.22, specular_prob: 0.35 },
    // 6: Ceiling emitter
    { albedo: Vec3::zero(), emission: Vec3::new(14.0, 13.0, 11.5), roughness: 1.0, specular_prob: 0.0 },
  ]

  let prims : Array[Primitive] = []
  // Cornell box: x in [-2, 2], y in [0, 4], z in [-4, 2]
  // Floor
  push_quad(prims, Vec3::new(-2.0, 0.0, 2.0), Vec3::new(2.0, 0.0, 2.0), Vec3::new(2.0, 0.0, -4.0), Vec3::new(-2.0, 0.0, -4.0), 0)
  // Ceiling
  push_quad(prims, Vec3::new(-2.0, 4.0, -4.0), Vec3::new(2.0, 4.0, -4.0), Vec3::new(2.0, 4.0, 2.0), Vec3::new(-2.0, 4.0, 2.0), 0)
  // Back wall
  push_quad(prims, Vec3::new(-2.0, 0.0, -4.0), Vec3::new(2.0, 0.0, -4.0), Vec3::new(2.0, 4.0, -4.0), Vec3::new(-2.0, 4.0, -4.0), 0)
  // Left red wall
  push_quad(prims, Vec3::new(-2.0, 0.0, 2.0), Vec3::new(-2.0, 0.0, -4.0), Vec3::new(-2.0, 4.0, -4.0), Vec3::new(-2.0, 4.0, 2.0), 1)
  // Right green wall
  push_quad(prims, Vec3::new(2.0, 0.0, -4.0), Vec3::new(2.0, 0.0, 2.0), Vec3::new(2.0, 4.0, 2.0), Vec3::new(2.0, 4.0, -4.0), 2)

  // Tall box (left-rear)
  push_rotated_box(prims, Vec3::new(-0.72, 1.05, -2.55), Vec3::new(0.55, 1.05, 0.55), 0.34 + 0.05 * t, 3)
  // Short box (right-front)
  push_rotated_box(prims, Vec3::new(0.75, 0.52, -1.65), Vec3::new(0.56, 0.52, 0.56), -0.38 - 0.04 * t, 4)

  // Floating hero sphere & pedestal sphere for curved indirect bounce geometry
  prims.push(Primitive::sphere(Vec3::new(0.75, 1.50 + 0.05 * sin_d(t), -1.65), 0.44, 5))
  prims.push(Primitive::sphere(Vec3::new(-0.65, 0.42, -1.15), 0.42, 0))

  // Overhead emitter panel geometry
  push_quad(
    prims,
    Vec3::new(-0.65, 3.96, -2.65),
    Vec3::new(0.65, 3.96, -2.65),
    Vec3::new(0.65, 3.96, -1.35),
    Vec3::new(-0.65, 3.96, -1.35),
    6,
  )

  let lights : Array[AreaLight] = [
    AreaLight::new(
      Vec3::new(0.0, 3.94, -2.0),
      Vec3::new(1.3, 0.0, 0.0),
      Vec3::new(0.0, 0.0, -1.3),
      Vec3::new(14.0, 13.0, 11.5),
    ),
    AreaLight::new(
      Vec3::new(-1.94, 2.8, -2.0 + 0.3 * sin_d(t)),
      Vec3::new(0.0, 0.0, -0.7),
      Vec3::new(0.0, 0.7, 0.0),
      Vec3::new(5.5, 2.2, 1.6),
    ),
    AreaLight::new(
      Vec3::new(1.94, 2.8, -2.0 - 0.3 * sin_d(t)),
      Vec3::new(0.0, 0.0, 0.7),
      Vec3::new(0.0, 0.7, 0.0),
      Vec3::new(1.8, 5.2, 2.4),
    ),
  ]

  let bvh = build_bvh(prims, 0)
  { materials, lights, bvh }
}
