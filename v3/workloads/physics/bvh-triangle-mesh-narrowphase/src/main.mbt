fn hash_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let scaled = x * scale
  let clamped = if scaled > 1.0e14 {
    1.0e14
  } else if scaled < -1.0e14 {
    -1.0e14
  } else {
    scaled
  }
  clamped.round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let tris = build_canyon_terrain_mesh()
  let bvh = StaticMeshBvh::build(tris)
  let stats = BvhQueryStats::new()

  let hulls : Array[ConvexPolytope] = [
    make_truncated_octahedron(0.85, Vec3::new(-3.2, 4.2, -7.5), Vec3::new(1.4, -1.2, 3.6), Vec3::new(0.2, 0.4, 0.1)),
    make_icosahedron(0.95, Vec3::new(3.5, 4.6, -6.0), Vec3::new(-1.3, -1.0, 3.1), Vec3::new(0.5, 0.1, 0.3)),
    make_truncated_octahedron(0.75, Vec3::new(0.4, 3.5, 7.2), Vec3::new(0.3, -0.8, -3.4), Vec3::new(0.1, 0.7, 0.4)),
    make_icosahedron(0.80, Vec3::new(-1.2, 3.9, 0.5), Vec3::new(0.8, -1.4, 1.5), Vec3::new(0.3, 0.2, 0.6)),
  ]

  let gravity = Vec3::new(0.0, -9.81, 0.0)
  let dt = 0.035
  let steps = 48
  let mut total_contacts = 0
  let mut total_depth = 0.0
  let candidate_buf : Array[Int] = []
  let contact_queue : @deque.Deque[Double] = @deque.from_array([])

  for _step = 0; _step < steps; _step = _step + 1 {
    for hi = 0; hi < hulls.length(); hi = hi + 1 {
      let hull = hulls[hi]
      hull.vel = hull.vel.add(gravity.scale(dt))
      hull.pos = hull.pos.add(hull.vel.scale(dt))
      hull.rot = hull.rot.add(Vec3::new(0.45, 0.65, 0.35).scale(dt))

      candidate_buf.clear()
      bvh.query_aabb(hull.world_aabb(), candidate_buf, stats)
      if !candidate_buf.is_empty() {
        let wverts = hull.world_verts()
        let mut deepest_depth = 0.0
        let mut deepest_n = Vec3::zero()
        let mut hit_any = false
        for ci = 0; ci < candidate_buf.length(); ci = ci + 1 {
          let tid = candidate_buf[ci]
          match narrowphase_hull_vs_tri(hull, wverts, bvh.triangles[tid], tid) {
            Some(hit) => {
              total_contacts = total_contacts + 1
              total_depth = total_depth + hit.depth
              contact_queue.push_back(hit.depth)
              if contact_queue.length() > 32 {
                let _ = contact_queue.pop_front()
              }
              if hit.depth > deepest_depth {
                deepest_depth = hit.depth
                deepest_n = hit.normal
                hit_any = true
              }
            }
            None => ()
          }
        }
        if hit_any {
          hull.pos = hull.pos.add(deepest_n.scale(deepest_depth * 0.85))
          let vn = hull.vel.dot(deepest_n)
          if vn < 0.0 {
            hull.vel = hull.vel.sub(deepest_n.scale(1.55 * vn))
          }
        }
      }
    }
  }

  if total_contacts <= 0 || stats.aabb_tests <= 0 || stats.candidate_tris <= 0 {
    abort("BVH narrowphase did not register any mesh contacts")
  }

  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = hash_mix(h, bvh.triangles.length().to_uint64())
  h = hash_mix(h, bvh.nodes.length().to_uint64())
  h = hash_mix(h, stats.aabb_tests.to_uint64())
  h = hash_mix(h, stats.leaf_visits.to_uint64())
  h = hash_mix(h, stats.candidate_tris.to_uint64())
  h = hash_mix(h, total_contacts.to_uint64())
  h = hash_mix(h, quantize_f64(total_depth, 100000.0))
  for hi = 0; hi < hulls.length(); hi = hi + 1 {
    let hull = hulls[hi]
    h = hash_mix(h, quantize_f64(hull.pos.x, 10000.0))
    h = hash_mix(h, quantize_f64(hull.pos.y, 10000.0))
    h = hash_mix(h, quantize_f64(hull.pos.z, 10000.0))
    h = hash_mix(h, quantize_f64(hull.vel.norm(), 10000.0))
  }
  while !contact_queue.is_empty() {
    match contact_queue.pop_front() {
      Some(d) => h = hash_mix(h, quantize_f64(d, 100000.0))
      None => ()
    }
  }
  h
}
