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

pub enum PrimShape {
  Triangle(Vec3, Vec3, Vec3, Vec3)
  Sphere(Vec3, Double)
}

pub struct Primitive {
  shape : PrimShape
  bounds : Aabb
  centroid : Vec3
  mat_id : Int
  light_id : Int // -1 if not a light emitter
}

pub fn Primitive::tri(v0 : Vec3, v1 : Vec3, v2 : Vec3, mat_id : Int, light_id : Int) -> Primitive {
  let e1 = v1.sub(v0)
  let e2 = v2.sub(v0)
  let n = e1.cross(e2).norm()
  let bmin = v0.min_v(v1).min_v(v2)
  let bmax = v0.max_v(v1).max_v(v2)
  let centroid = v0.add(v1).add(v2).scale(1.0 / 3.0)
  { shape: Triangle(v0, e1, e2, n), bounds: { bmin, bmax }, centroid, mat_id, light_id }
}

pub fn Primitive::sphere(center : Vec3, radius : Double, mat_id : Int) -> Primitive {
  let r = Vec3::splat(radius)
  {
    shape: Sphere(center, radius),
    bounds: { bmin: center.sub(r), bmax: center.add(r) },
    centroid: center,
    mat_id,
    light_id: -1,
  }
}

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
    if c < mid { left.push(p) } else { right.push(p) }
  }
  if left.length() == 0 || right.length() == 0 {
    let half = prims.length() / 2
    let l2 : Array[Primitive] = []
    let r2 : Array[Primitive] = []
    for i = 0; i < prims.length(); i = i + 1 {
      if i < half { l2.push(prims[i]) } else { r2.push(prims[i]) }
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

pub fn AreaLight::sample_point(self : AreaLight, u : Double, v : Double) -> (Vec3, Vec3, Double) {
  let pos = self.origin.add(self.edge_u.scale(u)).add(self.edge_v.scale(v))
  (pos, self.normal, 1.0 / self.area)
}

pub struct Ray {
  origin : Vec3
  dir : Vec3
  inv_dir : Vec3
}

pub fn Ray::new(origin : Vec3, dir : Vec3) -> Ray raise VcmError {
  let l2 = dir.len_sq()
  if l2 < 1.0e-12 {
    raise SingularRay
  }
  let nd = dir.scale(1.0 / l2.sqrt())
  let inv = fn(v : Double) -> Double {
    if abs_d(v) < 1.0e-9 {
      if v < 0.0 { -1.0e9 } else { 1.0e9 }
    } else {
      1.0 / v
    }
  }
  { origin, dir: nd, inv_dir: Vec3::new(inv(nd.x), inv(nd.y), inv(nd.z)) }
}

pub struct Hit {
  t : Double
  pos : Vec3
  geom_normal : Vec3 // outward normal (important for dielectric entering/exiting!)
  shading_normal : Vec3
  mat_id : Int
  light_id : Int
}

fn intersect_aabb(box : Aabb, ray : Ray, t_min : Double, t_max : Double) -> Double {
  let tx1 = (box.bmin.x - ray.origin.x) * ray.inv_dir.x
  let tx2 = (box.bmax.x - ray.origin.x) * ray.inv_dir.x
  let mut tmin = max_d(min_d(tx1, tx2), t_min)
  let mut tmax = min_d(max_d(tx1, tx2), t_max)

  let ty1 = (box.bmin.y - ray.origin.y) * ray.inv_dir.y
  let ty2 = (box.bmax.y - ray.origin.y) * ray.inv_dir.y
  tmin = max_d(min_d(ty1, ty2), tmin)
  tmax = min_d(max_d(ty1, ty2), tmax)

  let tz1 = (box.bmin.z - ray.origin.z) * ray.inv_dir.z
  let tz2 = (box.bmax.z - ray.origin.z) * ray.inv_dir.z
  tmin = max_d(min_d(tz1, tz2), tmin)
  tmax = min_d(max_d(tz1, tz2), tmax)

  if tmax >= tmin { tmin } else { 1.0e30 }
}

fn intersect_prim(prim : Primitive, ray : Ray, t_min : Double, best_t : Double) -> Hit? {
  match prim.shape {
    Triangle(v0, e1, e2, gn) => {
      let h = ray.dir.cross(e2)
      let det = e1.dot(h)
      if abs_d(det) < 1.0e-9 {
        return None
      }
      let inv_det = 1.0 / det
      let s = ray.origin.sub(v0)
      let u = s.dot(h) * inv_det
      if u < 0.0 || u > 1.0 {
        return None
      }
      let q = s.cross(e1)
      let v = ray.dir.dot(q) * inv_det
      if v < 0.0 || u + v > 1.0 {
        return None
      }
      let t = e2.dot(q) * inv_det
      if t > t_min && t < best_t {
        let sn = if gn.dot(ray.dir) < 0.0 { gn } else { gn.neg() }
        Some({
          t,
          pos: ray.origin.add(ray.dir.scale(t)),
          geom_normal: gn,
          shading_normal: sn,
          mat_id: prim.mat_id,
          light_id: prim.light_id,
        })
      } else {
        None
      }
    }
    Sphere(center, radius) => {
      let oc = ray.origin.sub(center)
      let b = oc.dot(ray.dir)
      let c = oc.dot(oc) - radius * radius
      let disc = b * b - c
      if disc < 0.0 {
        return None
      }
      let sq = disc.sqrt()
      let mut t = -b - sq
      if t <= t_min || t >= best_t {
        t = -b + sq
      }
      if t > t_min && t < best_t {
        let pos = ray.origin.add(ray.dir.scale(t))
        let gn = pos.sub(center).scale(1.0 / radius)
        let sn = if gn.dot(ray.dir) < 0.0 { gn } else { gn.neg() }
        Some({
          t,
          pos,
          geom_normal: gn,
          shading_normal: sn,
          mat_id: prim.mat_id,
          light_id: prim.light_id,
        })
      } else {
        None
      }
    }
  }
}

pub struct Scene {
  materials : Array[BsdfKind]
  lights : Array[AreaLight]
  bvh : BvhNode
  scene_radius : Double
}

fn trace_bvh_tail(
  node : BvhNode,
  stack : Array[BvhNode],
  ray : Ray,
  t_min : Double,
  best_t : Double,
  best_hit : Hit?,
) -> Hit? {
  let mut bt = best_t
  let mut bh = best_hit
  match node {
    Leaf(_, prims) => {
      for i = 0; i < prims.length(); i = i + 1 {
        match intersect_prim(prims[i], ray, t_min, bt) {
          Some(h) => { bt = h.t; bh = Some(h) }
          None => ()
        }
      }
      match stack.pop() {
        Some(next) => trace_bvh_tail(next, stack, ray, t_min, bt, bh)
        None => bh
      }
    }
    Internal(_, left, right) => {
      let dl = intersect_aabb(left.bounds(), ray, t_min, bt)
      let dr = intersect_aabb(right.bounds(), ray, t_min, bt)
      if dl < 1.0e29 && dr < 1.0e29 {
        if dl <= dr {
          stack.push(right)
          trace_bvh_tail(left, stack, ray, t_min, bt, bh)
        } else {
          stack.push(left)
          trace_bvh_tail(right, stack, ray, t_min, bt, bh)
        }
      } else if dl < 1.0e29 {
        trace_bvh_tail(left, stack, ray, t_min, bt, bh)
      } else if dr < 1.0e29 {
        trace_bvh_tail(right, stack, ray, t_min, bt, bh)
      } else {
        match stack.pop() {
          Some(next) => trace_bvh_tail(next, stack, ray, t_min, bt, bh)
          None => bh
        }
      }
    }
  }
}

pub fn Scene::trace(self : Scene, ray : Ray, t_max : Double) -> Hit? {
  if intersect_aabb(self.bvh.bounds(), ray, 1.0e-4, t_max) >= 1.0e29 {
    return None
  }
  let stack : Array[BvhNode] = []
  trace_bvh_tail(self.bvh, stack, ray, 1.0e-4, t_max, None)
}

fn vis_bvh_tail(
  node : BvhNode,
  stack : Array[BvhNode],
  ray : Ray,
  t_max : Double,
) -> Bool {
  match node {
    Leaf(_, prims) => {
      for i = 0; i < prims.length(); i = i + 1 {
        match intersect_prim(prims[i], ray, 1.0e-4, t_max) {
          Some(_) => return false
          None => ()
        }
      }
      match stack.pop() {
        Some(next) => vis_bvh_tail(next, stack, ray, t_max)
        None => true
      }
    }
    Internal(_, left, right) => {
      let dl = intersect_aabb(left.bounds(), ray, 1.0e-4, t_max)
      let dr = intersect_aabb(right.bounds(), ray, 1.0e-4, t_max)
      if dl < 1.0e29 && dr < 1.0e29 {
        stack.push(right)
        vis_bvh_tail(left, stack, ray, t_max)
      } else if dl < 1.0e29 {
        vis_bvh_tail(left, stack, ray, t_max)
      } else if dr < 1.0e29 {
        vis_bvh_tail(right, stack, ray, t_max)
      } else {
        match stack.pop() {
          Some(next) => vis_bvh_tail(next, stack, ray, t_max)
          None => true
        }
      }
    }
  }
}

pub fn Scene::visible(self : Scene, a : Vec3, n_a : Vec3, b : Vec3) -> Bool {
  let diff = b.sub(a)
  let dist = diff.len()
  if dist < 3.0e-3 {
    return true
  }
  let dir = diff.scale(1.0 / dist)
  let ray = try {
    Ray::new(a.add(n_a.scale(2.5e-3)), dir)
  } catch {
    _ => return false
  }
  if intersect_aabb(self.bvh.bounds(), ray, 1.0e-4, dist - 5.0e-3) >= 1.0e29 {
    return true
  }
  let stack : Array[BvhNode] = []
  vis_bvh_tail(self.bvh, stack, ray, dist - 5.0e-3)
}

fn push_quad(prims : Array[Primitive], a : Vec3, b : Vec3, c : Vec3, d : Vec3, mat : Int, light_id : Int) -> Unit {
  prims.push(Primitive::tri(a, b, c, mat, light_id))
  prims.push(Primitive::tri(a, c, d, mat, light_id))
}

fn push_box(prims : Array[Primitive], center : Vec3, half : Vec3, yaw : Double, mat : Int) -> Unit {
  let cy = cos_d(yaw)
  let sy = sin_d(yaw)
  let xf = fn(lx : Double, ly : Double, lz : Double) -> Vec3 {
    Vec3::new(center.x + lx * cy + lz * sy, center.y + ly, center.z - lx * sy + lz * cy)
  }
  let p0 = xf(-half.x, -half.y, -half.z)
  let p1 = xf(half.x, -half.y, -half.z)
  let p2 = xf(half.x, half.y, -half.z)
  let p3 = xf(-half.x, half.y, -half.z)
  let p4 = xf(-half.x, -half.y, half.z)
  let p5 = xf(half.x, -half.y, half.z)
  let p6 = xf(half.x, half.y, half.z)
  let p7 = xf(-half.x, half.y, half.z)
  push_quad(prims, p4, p5, p6, p7, mat, -1)
  push_quad(prims, p1, p0, p3, p2, mat, -1)
  push_quad(prims, p5, p1, p2, p6, mat, -1)
  push_quad(prims, p0, p4, p7, p3, mat, -1)
  push_quad(prims, p7, p6, p2, p3, mat, -1)
  push_quad(prims, p0, p1, p5, p4, mat, -1)
}

/// Classic SmallVCM caustic Cornell Box: glass sphere + glossy gold sphere + mirror plinth + diffuse walls.
pub fn Scene::build_caustic_box() -> Scene {
  let materials : Array[BsdfKind] = [
    Diffuse(Vec3::new(0.76, 0.74, 0.70)),                         // 0: matte plaster
    Diffuse(Vec3::new(0.78, 0.14, 0.12)),                         // 1: crimson wall
    Diffuse(Vec3::new(0.14, 0.68, 0.22)),                         // 2: emerald wall
    Dielectric(1.5, Vec3::new(0.96, 0.99, 0.98)),                 // 3: refractive glass sphere (SDS caustics!)
    Glossy(Vec3::new(0.20, 0.16, 0.08), Vec3::new(0.72, 0.56, 0.22), 28), // 4: glossy gold sphere
    Mirror(Vec3::new(0.90, 0.92, 0.95)),                          // 5: silver mirror monolith
    Glossy(Vec3::new(0.45, 0.46, 0.50), Vec3::new(0.32, 0.34, 0.38), 16), // 6: glossy floor tile
    Emissive(Vec3::new(22.0, 20.0, 17.5)),                        // 7: overhead ceiling emitter
    Emissive(Vec3::new(9.0, 6.2, 3.8)),                           // 8: warm side sconce emitter
  ]

  let prims : Array[Primitive] = []
  // Floor (glossy tile for SDS caustic reflection!)
  push_quad(prims, Vec3::new(-2.0, 0.0, 2.0), Vec3::new(2.0, 0.0, 2.0), Vec3::new(2.0, 0.0, -4.0), Vec3::new(-2.0, 0.0, -4.0), 6, -1)
  // Ceiling
  push_quad(prims, Vec3::new(-2.0, 4.0, -4.0), Vec3::new(2.0, 4.0, -4.0), Vec3::new(2.0, 4.0, 2.0), Vec3::new(-2.0, 4.0, 2.0), 0, -1)
  // Back wall
  push_quad(prims, Vec3::new(-2.0, 0.0, -4.0), Vec3::new(2.0, 0.0, -4.0), Vec3::new(2.0, 4.0, -4.0), Vec3::new(-2.0, 4.0, -4.0), 0, -1)
  // Left red wall
  push_quad(prims, Vec3::new(-2.0, 0.0, 2.0), Vec3::new(-2.0, 0.0, -4.0), Vec3::new(-2.0, 4.0, -4.0), Vec3::new(-2.0, 4.0, 2.0), 1, -1)
  // Right green wall
  push_quad(prims, Vec3::new(2.0, 0.0, -4.0), Vec3::new(2.0, 0.0, 2.0), Vec3::new(2.0, 4.0, 2.0), Vec3::new(2.0, 4.0, -4.0), 2, -1)

  // Hero Refractive Glass Sphere (focuses light into bright floor/wall caustics for VM!)
  prims.push(Primitive::sphere(Vec3::new(-0.62, 0.64, -1.65), 0.62, 3))
  // Glossy Gold Sphere
  prims.push(Primitive::sphere(Vec3::new(0.74, 0.56, -2.25), 0.56, 4))
  // Rear Mirror Monolith (reflects glass caustics -> SDS paths!)
  push_box(prims, Vec3::new(-0.85, 1.25, -3.15), Vec3::new(0.50, 1.25, 0.22), 0.32, 5)
  // Diffuse pedestal block under right side
  push_box(prims, Vec3::new(0.95, 0.35, -1.15), Vec3::new(0.36, 0.35, 0.36), -0.45, 0)

  // Area Light 0: Overhead square light panel
  push_quad(
    prims,
    Vec3::new(-0.55, 3.96, -2.55),
    Vec3::new(0.55, 3.96, -2.55),
    Vec3::new(0.55, 3.96, -1.45),
    Vec3::new(-0.55, 3.96, -1.45),
    7,
    0,
  )
  // Area Light 1: Side warm accent emitter
  push_quad(
    prims,
    Vec3::new(-1.96, 2.2, -1.55),
    Vec3::new(-1.96, 2.2, -2.35),
    Vec3::new(-1.96, 3.0, -2.35),
    Vec3::new(-1.96, 3.0, -1.55),
    8,
    1,
  )

  let lights : Array[AreaLight] = [
    AreaLight::new(
      Vec3::new(0.0, 3.95, -2.0),
      Vec3::new(1.1, 0.0, 0.0),
      Vec3::new(0.0, 0.0, -1.1),
      Vec3::new(22.0, 20.0, 17.5),
    ),
    AreaLight::new(
      Vec3::new(-1.95, 2.6, -1.95),
      Vec3::new(0.0, 0.0, -0.8),
      Vec3::new(0.0, 0.8, 0.0),
      Vec3::new(9.0, 6.2, 3.8),
    ),
  ]

  let bvh = build_bvh(prims, 0)
  { materials, lights, bvh, scene_radius: 4.2 }
}
