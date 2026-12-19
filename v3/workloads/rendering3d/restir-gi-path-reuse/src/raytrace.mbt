pub struct Ray {
  origin : Vec3
  dir : Vec3
  inv_dir : Vec3
}

pub fn Ray::new(origin : Vec3, dir : Vec3) -> Ray raise GiError {
  let l2 = dir.len_sq()
  if l2 < 1.0e-12 {
    raise DegenerateRay
  }
  let nd = dir.scale(1.0 / l2.sqrt())
  let safe_inv = fn(v : Double) -> Double {
    if abs_d(v) < 1.0e-9 {
      if v < 0.0 { -1.0e9 } else { 1.0e9 }
    } else {
      1.0 / v
    }
  }
  {
    origin,
    dir: nd,
    inv_dir: Vec3::new(safe_inv(nd.x), safe_inv(nd.y), safe_inv(nd.z)),
  }
}

pub struct Hit {
  t : Double
  pos : Vec3
  normal : Vec3
  mat_id : Int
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
        let n = if gn.dot(ray.dir) < 0.0 { gn } else { gn.neg() }
        Some({ t, pos: ray.origin.add(ray.dir.scale(t)), normal: n, mat_id: prim.mat_id })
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
        let mut n = pos.sub(center).scale(1.0 / radius)
        if n.dot(ray.dir) > 0.0 {
          n = n.neg()
        }
        Some({ t, pos, normal: n, mat_id: prim.mat_id })
      } else {
        None
      }
    }
  }
}

/// Tail-recursive worklist BVH closest-hit traversal (exercises Wasm 3.0 tail-call + GC).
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
          Some(h) => {
            bt = h.t
            bh = Some(h)
          }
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

pub fn trace_closest(scene : Scene, ray : Ray, t_max : Double) -> Hit? {
  if intersect_aabb(scene.bvh.bounds(), ray, 1.0e-4, t_max) >= 1.0e29 {
    return None
  }
  let stack : Array[BvhNode] = []
  trace_bvh_tail(scene.bvh, stack, ray, 1.0e-4, t_max, None)
}

fn visible_bvh_tail(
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
        Some(next) => visible_bvh_tail(next, stack, ray, t_max)
        None => true
      }
    }
    Internal(_, left, right) => {
      let dl = intersect_aabb(left.bounds(), ray, 1.0e-4, t_max)
      let dr = intersect_aabb(right.bounds(), ray, 1.0e-4, t_max)
      if dl < 1.0e29 && dr < 1.0e29 {
        stack.push(right)
        visible_bvh_tail(left, stack, ray, t_max)
      } else if dl < 1.0e29 {
        visible_bvh_tail(left, stack, ray, t_max)
      } else if dr < 1.0e29 {
        visible_bvh_tail(right, stack, ray, t_max)
      } else {
        match stack.pop() {
          Some(next) => visible_bvh_tail(next, stack, ray, t_max)
          None => true
        }
      }
    }
  }
}

pub fn is_visible(scene : Scene, a : Vec3, n_a : Vec3, b : Vec3) -> Bool {
  let diff = b.sub(a)
  let dist = diff.len()
  if dist < 2.0e-3 {
    return true
  }
  let dir = diff.scale(1.0 / dist)
  let origin = a.add(n_a.scale(2.5e-3))
  let ray = try {
    Ray::new(origin, dir)
  } catch {
    _ => return false
  }
  if intersect_aabb(scene.bvh.bounds(), ray, 1.0e-4, dist - 5.0e-3) >= 1.0e29 {
    return true
  }
  let stack : Array[BvhNode] = []
  visible_bvh_tail(scene.bvh, stack, ray, dist - 5.0e-3)
}

/// Cosine-weighted hemisphere direction + PDF = cos(theta) / pi.
pub fn sample_cosine_hemisphere(n : Vec3, u1 : Double, u2 : Double) -> (Vec3, Double) {
  let r = u1.sqrt()
  let phi = TAU * u2
  let lx = r * cos_d(phi)
  let ly = r * sin_d(phi)
  let lz = max_d(0.0, 1.0 - u1).sqrt()
  let onb = Onb::from_normal(n)
  let world_d = onb.to_world(Vec3::new(lx, ly, lz)).norm()
  let pdf = max_d(lz * INV_PI, 1.0e-6)
  (world_d, pdf)
}

/// Evaluate direct illumination via Next Event Estimation (NEE) at a shading point.
pub fn eval_direct_nee(scene : Scene, pos : Vec3, normal : Vec3, mat : Material, rng : Pcg32) -> Vec3 {
  let n_lights = scene.lights.length()
  let li = (rng.next_u32().reinterpret_as_int() & 0x7fffffff) % n_lights
  let light = scene.lights[li]
  let (lpos, ln, pdf_area) = light.sample(rng.next_f64(), rng.next_f64())
  let to_l = lpos.sub(pos)
  let dist_sq = to_l.len_sq()
  if dist_sq < 1.0e-5 {
    return Vec3::zero()
  }
  let inv_d = 1.0 / dist_sq.sqrt()
  let ldir = to_l.scale(inv_d)
  let cos_s = normal.dot(ldir)
  let cos_l = ldir.neg().dot(ln)
  if cos_s <= 1.0e-4 || cos_l <= 1.0e-4 {
    return Vec3::zero()
  }
  if !is_visible(scene, pos, normal, lpos) {
    return Vec3::zero()
  }
  let brdf = mat.albedo.scale(INV_PI)
  let geom = (cos_s * cos_l) / (dist_sq + 0.01)
  let weight = (n_lights.to_double() / pdf_area) * geom
  brdf.mul(light.emission).scale(weight)
}
