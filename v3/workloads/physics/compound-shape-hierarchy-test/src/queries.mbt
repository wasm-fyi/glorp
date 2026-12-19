pub struct RayHit {
  t : Double
  point : Vec3
  normal : Vec3
  material_id : Int
}

pub struct QueryStats {
  mut bvh_visits : Int
  mut leaf_evals : Int
  mut ray_hits : Int
  mut closest_queries : Int
  mut pair_overlaps : Int
}

pub fn QueryStats::new() -> QueryStats {
  { bvh_visits: 0, leaf_evals: 0, ray_hits: 0, closest_queries: 0, pair_overlaps: 0 }
}

fn ray_aabb_dist(origin : Vec3, inv_dir : Vec3, box : Aabb, max_t : Double) -> (Bool, Double) {
  let tx1 = (box.min.x - origin.x) * inv_dir.x
  let tx2 = (box.max.x - origin.x) * inv_dir.x
  let mut tmin = min_d(tx1, tx2)
  let mut tmax = max_d(tx1, tx2)

  let ty1 = (box.min.y - origin.y) * inv_dir.y
  let ty2 = (box.max.y - origin.y) * inv_dir.y
  tmin = max_d(tmin, min_d(ty1, ty2))
  tmax = min_d(tmax, max_d(ty1, ty2))

  let tz1 = (box.min.z - origin.z) * inv_dir.z
  let tz2 = (box.max.z - origin.z) * inv_dir.z
  tmin = max_d(tmin, min_d(tz1, tz2))
  tmax = min_d(tmax, max_d(tz1, tz2))

  if tmax >= max_d(0.0, tmin) && tmin <= max_t {
    (true, max_d(0.0, tmin))
  } else {
    (false, 1.0e30)
  }
}

fn ray_triangle(orig : Vec3, dir : Vec3, t : Tri, max_t : Double) -> (Bool, Double, Vec3) {
  let e1 = t.b.sub(t.a)
  let e2 = t.c.sub(t.a)
  let pvec = dir.cross(e2)
  let det = e1.dot(pvec)
  if abs_d(det) < 1.0e-10 {
    return (false, max_t, Vec3::zero())
  }
  let inv_det = 1.0 / det
  let tvec = orig.sub(t.a)
  let u = tvec.dot(pvec) * inv_det
  if u < 0.0 || u > 1.0 {
    return (false, max_t, Vec3::zero())
  }
  let qvec = tvec.cross(e1)
  let v = dir.dot(qvec) * inv_det
  if v < 0.0 || u + v > 1.0 {
    return (false, max_t, Vec3::zero())
  }
  let dist = e2.dot(qvec) * inv_det
  if dist >= 0.0 && dist <= max_t {
    let mut n = e1.cross(e2).normalized()
    if n.dot(dir) > 0.0 { n = n.scale(-1.0) }
    (true, dist, n)
  } else {
    (false, max_t, Vec3::zero())
  }
}

fn ray_tri_bvh(node : TriBvh, orig : Vec3, dir : Vec3, inv_dir : Vec3, max_t : Double) -> (Bool, Double, Vec3) {
  match node {
    TriLeaf(box, tris) => {
      let (ok, _) = ray_aabb_dist(orig, inv_dir, box, max_t)
      if !ok { return (false, max_t, Vec3::zero()) }
      let mut best_t = max_t
      let mut best_n = Vec3::zero()
      let mut hit = false
      for i = 0; i < tris.length(); i = i + 1 {
        let (h, t, n) = ray_triangle(orig, dir, tris[i], best_t)
        if h && t < best_t {
          best_t = t
          best_n = n
          hit = true
        }
      }
      (hit, best_t, best_n)
    }
    TriBranch(box, left, right) => {
      let (ok, _) = ray_aabb_dist(orig, inv_dir, box, max_t)
      if !ok { return (false, max_t, Vec3::zero()) }
      let (hl, tl, nl) = ray_tri_bvh(left, orig, dir, inv_dir, max_t)
      let limit = if hl { tl } else { max_t }
      let (hr, tr, nr) = ray_tri_bvh(right, orig, dir, inv_dir, limit)
      if hr { (true, tr, nr) } else if hl { (true, tl, nl) } else { (false, max_t, Vec3::zero()) }
    }
  }
}

pub fn ray_local_shape(shape : ShapeVariant, orig : Vec3, dir : Vec3, max_t : Double) -> (Bool, Double, Vec3) {
  match shape {
    Sphere(r) => {
      let b = orig.dot(dir)
      let c = orig.norm2() - r * r
      let disc = b * b - c
      if disc < 0.0 { return (false, max_t, Vec3::zero()) }
      let sq = disc.sqrt()
      let t = -b - sq
      if t >= 0.0 && t <= max_t {
        let hit_p = orig.add(dir.scale(t))
        (true, t, hit_p.normalized())
      } else {
        (false, max_t, Vec3::zero())
      }
    }
    Capsule(hh, r) => {
      // Sample closest slab along capsule segment y in [-hh, hh] + sphere tests at caps & cylinder
      let a = dir.x * dir.x + dir.z * dir.z
      let b = orig.x * dir.x + orig.z * dir.z
      let c = orig.x * orig.x + orig.z * orig.z - r * r
      let mut best_t = max_t
      let mut best_n = Vec3::zero()
      let mut hit = false
      if a > 1.0e-12 {
        let disc = b * b - a * c
        if disc >= 0.0 {
          let t = (-b - disc.sqrt()) / a
          if t >= 0.0 && t <= best_t {
            let p = orig.add(dir.scale(t))
            if p.y >= -hh && p.y <= hh {
              best_t = t
              best_n = Vec3::new(p.x, 0.0, p.z).normalized()
              hit = true
            }
          }
        }
      }
      for cap = 0; cap < 2; cap = cap + 1 {
        let cy = if cap == 0 { -hh } else { hh }
        let oc = Vec3::new(orig.x, orig.y - cy, orig.z)
        let bc = oc.dot(dir)
        let cc = oc.norm2() - r * r
        let disc = bc * bc - cc
        if disc >= 0.0 {
          let t = -bc - disc.sqrt()
          if t >= 0.0 && t <= best_t {
            best_t = t
            best_n = oc.add(dir.scale(t)).normalized()
            hit = true
          }
        }
      }
      (hit, best_t, best_n)
    }
    BoxShape(ext) => {
      let inv = Vec3::new(
        if abs_d(dir.x) > 1.0e-12 { 1.0 / dir.x } else { 1.0e12 },
        if abs_d(dir.y) > 1.0e-12 { 1.0 / dir.y } else { 1.0e12 },
        if abs_d(dir.z) > 1.0e-12 { 1.0 / dir.z } else { 1.0e12 },
      )
      let (ok, t) = ray_aabb_dist(orig, inv, Aabb::new(ext.scale(-1.0), ext), max_t)
      if !ok { return (false, max_t, Vec3::zero()) }
      let p = orig.add(dir.scale(t))
      let dx = abs_d(abs_d(p.x) - ext.x)
      let dy = abs_d(abs_d(p.y) - ext.y)
      let dz = abs_d(abs_d(p.z) - ext.z)
      let n = if dx <= dy && dx <= dz {
        Vec3::new(if p.x >= 0.0 { 1.0 } else { -1.0 }, 0.0, 0.0)
      } else if dy <= dz {
        Vec3::new(0.0, if p.y >= 0.0 { 1.0 } else { -1.0 }, 0.0)
      } else {
        Vec3::new(0.0, 0.0, if p.z >= 0.0 { 1.0 } else { -1.0 })
      }
      (true, t, n)
    }
    Hull(h) => {
      let inv = Vec3::new(
        if abs_d(dir.x) > 1.0e-12 { 1.0 / dir.x } else { 1.0e12 },
        if abs_d(dir.y) > 1.0e-12 { 1.0 / dir.y } else { 1.0e12 },
        if abs_d(dir.z) > 1.0e-12 { 1.0 / dir.z } else { 1.0e12 },
      )
      let (ok, t) = ray_aabb_dist(orig, inv, h.local_aabb, max_t)
      if !ok { return (false, max_t, Vec3::zero()) }
      let hit_p = orig.add(dir.scale(t))
      (true, t, hit_p.normalized())
    }
    Mesh(m) => {
      let inv = Vec3::new(
        if abs_d(dir.x) > 1.0e-12 { 1.0 / dir.x } else { 1.0e12 },
        if abs_d(dir.y) > 1.0e-12 { 1.0 / dir.y } else { 1.0e12 },
        if abs_d(dir.z) > 1.0e-12 { 1.0 / dir.z } else { 1.0e12 },
      )
      ray_tri_bvh(m.bvh, orig, dir, inv, max_t)
    }
    Compound(_) => (false, max_t, Vec3::zero())
  }
}

pub fn closest_local_shape(shape : ShapeVariant, p : Vec3) -> (Vec3, Vec3) {
  match shape {
    Sphere(r) => {
      let n = p.normalized()
      (n.scale(r), n)
    }
    Capsule(hh, r) => {
      let cy = clamp_d(p.y, -hh, hh)
      let center = Vec3::new(0.0, cy, 0.0)
      let d = p.sub(center).normalized()
      (center.add(d.scale(r)), d)
    }
    BoxShape(ext) => {
      let cp = Vec3::new(
        clamp_d(p.x, -ext.x, ext.x),
        clamp_d(p.y, -ext.y, ext.y),
        clamp_d(p.z, -ext.z, ext.z),
      )
      let diff = p.sub(cp)
      let n = if diff.norm2() > 1.0e-12 { diff.normalized() } else { Vec3::new(0.0, 1.0, 0.0) }
      (cp, n)
    }
    Hull(h) => {
      let mut best_v = h.verts[0]
      let mut best_d2 = p.sub(best_v).norm2()
      for i = 1; i < h.verts.length(); i = i + 1 {
        let d2 = p.sub(h.verts[i]).norm2()
        if d2 < best_d2 {
          best_d2 = d2
          best_v = h.verts[i]
        }
      }
      (best_v, p.sub(best_v).normalized())
    }
    Mesh(m) => {
      let mut best_p = m.tris[0].a
      let mut best_d2 = p.sub(best_p).norm2()
      let mut best_n = Vec3::new(0.0, 1.0, 0.0)
      for i = 0; i < m.tris.length(); i = i + 1 {
        let t = m.tris[i]
        let c = t.a.add(t.b).add(t.c).scale(1.0 / 3.0)
        let d2 = p.sub(c).norm2()
        if d2 < best_d2 {
          best_d2 = d2
          best_p = c
          best_n = t.b.sub(t.a).cross(t.c.sub(t.a)).normalized()
        }
      }
      (best_p, best_n)
    }
    Compound(_) => (Vec3::zero(), Vec3::new(0.0, 1.0, 0.0))
  }
}

pub fn make_dispatch() -> ShapeDispatch {
  {
    support_fn: support_local,
    closest_local_fn: closest_local_shape,
    ray_local_fn: ray_local_shape,
  }
}

struct RayBvhItem {
  neg_d : Double
  node : ChildBvh
}

impl Eq for RayBvhItem with equal(self, other) {
  self.neg_d == other.neg_d
}

impl Compare for RayBvhItem with compare(self, other) {
  if self.neg_d < other.neg_d { -1 } else if self.neg_d > other.neg_d { 1 } else { 0 }
}

pub fn raycast_compound(
  node : CompoundNode,
  orig : Vec3,
  dir : Vec3,
  max_t : Double,
  dispatch : ShapeDispatch,
  stats : QueryStats,
) -> RayHit? {
  let inv = Vec3::new(
    if abs_d(dir.x) > 1.0e-12 { 1.0 / dir.x } else { 1.0e12 },
    if abs_d(dir.y) > 1.0e-12 { 1.0 / dir.y } else { 1.0e12 },
    if abs_d(dir.z) > 1.0e-12 { 1.0 / dir.z } else { 1.0e12 },
  )
  let (ok, _) = ray_aabb_dist(orig, inv, node.cached_world_aabb, max_t)
  if !ok {
    return None
  }
  stats.bvh_visits = stats.bvh_visits + 1

  match node.shape {
    Compound(comp) => {
      // Ordered BVH traversal via priority queue keyed by ray-AABB entry distance
      let pq : @priority_queue.PriorityQueue[RayBvhItem] = @priority_queue.from_array([])
      pq.push({ neg_d: 0.0, node: comp.bvh })
      let mut best_t = max_t
      let mut best_hit : RayHit? = None
      while !pq.is_empty() {
        match pq.pop() {
          Some(item) => {
            let entry_d = -item.neg_d
            if entry_d > best_t {
              break
            }
            stats.bvh_visits = stats.bvh_visits + 1
            match item.node {
              ChildEmpty => ()
              ChildLeaf(_, child_idx) => {
                match raycast_compound(comp.children[child_idx], orig, dir, best_t, dispatch, stats) {
                  Some(h) => {
                    if h.t < best_t {
                      best_t = h.t
                      best_hit = Some(h)
                    }
                  }
                  None => ()
                }
              }
              ChildBranch(_, left, right) => {
                let (hl, dl) = ray_aabb_dist(orig, inv, child_bvh_aabb(left), best_t)
                if hl { pq.push({ neg_d: -dl, node: left }) }
                let (hr, dr) = ray_aabb_dist(orig, inv, child_bvh_aabb(right), best_t)
                if hr { pq.push({ neg_d: -dr, node: right }) }
              }
            }
          }
          None => break
        }
      }
      best_hit
    }
    _ => {
      stats.leaf_evals = stats.leaf_evals + 1
      let xf = node.cached_world_xf
      let l_orig = xf.inv_transform_point(orig)
      let l_dir = xf.inv_transform_dir(dir)
      let (hit, t, ln) = (dispatch.ray_local_fn)(node.shape, l_orig, l_dir, max_t)
      if hit {
        stats.ray_hits = stats.ray_hits + 1
        Some({
          t,
          point: orig.add(dir.scale(t)),
          normal: xf.transform_dir(ln),
          material_id: node.material_id,
        })
      } else {
        None
      }
    }
  }
}

pub fn closest_point_compound(
  node : CompoundNode,
  query_p : Vec3,
  dispatch : ShapeDispatch,
  stats : QueryStats,
  best_d2_in : Double,
) -> (Double, Vec3, Vec3) {
  let box_d2 = node.cached_world_aabb.dist2_to_point(query_p)
  if box_d2 > best_d2_in {
    return (best_d2_in, Vec3::zero(), Vec3::zero())
  }
  stats.bvh_visits = stats.bvh_visits + 1
  match node.shape {
    Compound(comp) => {
      let mut best_d2 = best_d2_in
      let mut best_pt = Vec3::zero()
      let mut best_n = Vec3::zero()
      let stack : Array[ChildBvh] = [comp.bvh]
      while !stack.is_empty() {
        let cur = stack.pop().unwrap()
        match cur {
          ChildEmpty => ()
          ChildLeaf(box, cid) => {
            if box.dist2_to_point(query_p) <= best_d2 {
              let (cd2, cpt, cn) = closest_point_compound(comp.children[cid], query_p, dispatch, stats, best_d2)
              if cd2 < best_d2 {
                best_d2 = cd2
                best_pt = cpt
                best_n = cn
              }
            }
          }
          ChildBranch(box, left, right) => {
            if box.dist2_to_point(query_p) <= best_d2 {
              let dl = child_bvh_aabb(left).dist2_to_point(query_p)
              let dr = child_bvh_aabb(right).dist2_to_point(query_p)
              if dl < dr {
                if dr <= best_d2 { stack.push(right) }
                if dl <= best_d2 { stack.push(left) }
              } else {
                if dl <= best_d2 { stack.push(left) }
                if dr <= best_d2 { stack.push(right) }
              }
            }
          }
        }
      }
      (best_d2, best_pt, best_n)
    }
    _ => {
      stats.leaf_evals = stats.leaf_evals + 1
      stats.closest_queries = stats.closest_queries + 1
      let xf = node.cached_world_xf
      let lp = xf.inv_transform_point(query_p)
      let (l_cp, l_n) = (dispatch.closest_local_fn)(node.shape, lp)
      let w_cp = xf.transform_point(l_cp)
      let d2 = query_p.sub(w_cp).norm2()
      (d2, w_cp, xf.transform_dir(l_n))
    }
  }
}

fn collide_leaves(
  a : CompoundNode,
  b : CompoundNode,
  dispatch : ShapeDispatch,
) -> (Bool, Double, Vec3) {
  // Support-difference penetration estimate along center-to-center & coordinate axes
  let ca = a.cached_world_aabb.min.add(a.cached_world_aabb.max).scale(0.5)
  let cb = b.cached_world_aabb.min.add(b.cached_world_aabb.max).scale(0.5)
  let diff = cb.sub(ca)
  let axes : Array[Vec3] = [
    if diff.norm2() > 1.0e-9 { diff.normalized() } else { Vec3::new(0.0, 1.0, 0.0) },
    Vec3::new(1.0, 0.0, 0.0),
    Vec3::new(0.0, 1.0, 0.0),
    Vec3::new(0.0, 0.0, 1.0),
    a.cached_world_xf.transform_dir(Vec3::new(0.0, 1.0, 0.0)),
    b.cached_world_xf.transform_dir(Vec3::new(0.0, 1.0, 0.0)),
  ]
  let mut min_pen = 1.0e30
  let mut best_axis = axes[0]
  for i = 0; i < axes.length(); i = i + 1 {
    let ax = axes[i]
    let la_pos = (dispatch.support_fn)(a.shape, a.cached_world_xf.inv_transform_dir(ax))
    let la_neg = (dispatch.support_fn)(a.shape, a.cached_world_xf.inv_transform_dir(ax.scale(-1.0)))
    let wa_max = a.cached_world_xf.transform_point(la_pos).dot(ax)
    let wa_min = a.cached_world_xf.transform_point(la_neg).dot(ax)

    let lb_pos = (dispatch.support_fn)(b.shape, b.cached_world_xf.inv_transform_dir(ax))
    let lb_neg = (dispatch.support_fn)(b.shape, b.cached_world_xf.inv_transform_dir(ax.scale(-1.0)))
    let wb_max = b.cached_world_xf.transform_point(lb_pos).dot(ax)
    let wb_min = b.cached_world_xf.transform_point(lb_neg).dot(ax)

    let overlap = min_d(wa_max, wb_max) - max_d(wa_min, wb_min)
    if overlap <= 0.0 {
      return (false, 0.0, Vec3::zero())
    }
    if overlap < min_pen {
      min_pen = overlap
      best_axis = ax
    }
  }
  (true, min_pen, best_axis)
}

pub fn collide_compounds(
  a : CompoundNode,
  b : CompoundNode,
  dispatch : ShapeDispatch,
  stats : QueryStats,
) -> (Int, Double) {
  if !a.cached_world_aabb.overlaps(b.cached_world_aabb) {
    return (0, 0.0)
  }
  stats.bvh_visits = stats.bvh_visits + 1
  match (a.shape, b.shape) {
    (Compound(ca), _) => {
      let mut hits = 0
      let mut pen_sum = 0.0
      for i = 0; i < ca.children.length(); i = i + 1 {
        let (h, p) = collide_compounds(ca.children[i], b, dispatch, stats)
        hits = hits + h
        pen_sum = pen_sum + p
      }
      (hits, pen_sum)
    }
    (_, Compound(cb)) => {
      let mut hits = 0
      let mut pen_sum = 0.0
      for j = 0; j < cb.children.length(); j = j + 1 {
        let (h, p) = collide_compounds(a, cb.children[j], dispatch, stats)
        hits = hits + h
        pen_sum = pen_sum + p
      }
      (hits, pen_sum)
    }
    _ => {
      stats.leaf_evals = stats.leaf_evals + 1
      let (ok, pen, _) = collide_leaves(a, b, dispatch)
      if ok {
        stats.pair_overlaps = stats.pair_overlaps + 1
        (1, pen)
      } else {
        (0, 0.0)
      }
    }
  }
}
