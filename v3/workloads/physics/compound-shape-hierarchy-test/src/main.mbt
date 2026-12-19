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

fn build_wedge_hull(w : Double, h : Double, d : Double) -> ShapeVariant {
  make_convex_hull([
    Vec3::new(-w, -h, -d),
    Vec3::new(w, -h, -d),
    Vec3::new(w, -h, d),
    Vec3::new(-w, -h, d),
    Vec3::new(-0.5 * w, h, -0.4 * d),
    Vec3::new(0.5 * w, h, -0.4 * d),
    Vec3::new(0.0, h, 0.6 * d),
  ])
}

fn build_turret_mesh() -> ShapeVariant {
  let tris : Array[Tri] = []
  let segs = 10
  let r_bot = 0.85
  let r_top = 0.52
  let h = 0.7
  for i = 0; i < segs; i = i + 1 {
    let a0 = 2.0 * @math.PI * i.to_double() / segs.to_double()
    let a1 = 2.0 * @math.PI * (i + 1).to_double() / segs.to_double()
    let b0 = Vec3::new(r_bot * @math.cos(a0), 0.0, r_bot * @math.sin(a0))
    let b1 = Vec3::new(r_bot * @math.cos(a1), 0.0, r_bot * @math.sin(a1))
    let t0 = Vec3::new(r_top * @math.cos(a0), h, r_top * @math.sin(a0))
    let t1 = Vec3::new(r_top * @math.cos(a1), h, r_top * @math.sin(a1))
    tris.push({ a: b0, b: b1, c: t1 })
    tris.push({ a: b0, b: t1, c: t0 })
    tris.push({ a: Vec3::new(0.0, h, 0.0), b: t0, c: t1 })
  }
  make_mesh_shape(tris)
}

fn build_articulated_rover() -> (CompoundNode, Array[CompoundNode]) {
  let leg_joints : Array[CompoundNode] = []
  let children : Array[CompoundNode] = []

  // Main chassis box + bumper hull + sensor sphere + turret mesh
  children.push(CompoundNode::new(RigidTransform::identity(), 1, BoxShape(Vec3::new(1.4, 0.4, 0.9))))
  children.push(CompoundNode::new(
    RigidTransform::new(Vec3::new(1.6, -0.05, 0.0), Quat::identity()),
    2,
    build_wedge_hull(0.45, 0.32, 0.8),
  ))
  children.push(CompoundNode::new(
    RigidTransform::new(Vec3::new(0.0, 0.55, 0.0), Quat::identity()),
    3,
    build_turret_mesh(),
  ))
  children.push(CompoundNode::new(
    RigidTransform::new(Vec3::new(0.9, 0.95, 0.0), Quat::identity()),
    4,
    Sphere(0.32),
  ))

  // 4 nested articulated leg sub-compounds (upper leg capsule + knee sphere + lower leg capsule + foot hull)
  let leg_offsets : Array[(Double, Double)] = [
    (1.0, 0.95), (1.0, -0.95), (-1.0, 0.95), (-1.0, -0.95),
  ]
  for i = 0; i < 4; i = i + 1 {
    let (lx, lz) = leg_offsets[i]
    let upper = CompoundNode::new(
      RigidTransform::new(Vec3::new(0.0, -0.45, 0.0), Quat::from_axis_angle(Vec3::new(0.0, 0.0, 1.0), 0.25)),
      10 + i,
      Capsule(0.42, 0.16),
    )
    let knee = CompoundNode::new(
      RigidTransform::new(Vec3::new(0.12, -0.95, 0.0), Quat::identity()),
      20 + i,
      Sphere(0.20),
    )
    let lower = CompoundNode::new(
      RigidTransform::new(Vec3::new(0.15, -1.45, 0.0), Quat::from_axis_angle(Vec3::new(0.0, 0.0, 1.0), -0.2)),
      30 + i,
      Capsule(0.45, 0.14),
    )
    let foot = CompoundNode::new(
      RigidTransform::new(Vec3::new(0.18, -1.95, 0.0), Quat::identity()),
      40 + i,
      build_wedge_hull(0.28, 0.12, 0.24),
    )
    let leg_compound = CompoundNode::new(
      RigidTransform::new(Vec3::new(lx, -0.2, lz), Quat::identity()),
      50 + i,
      make_compound_shape([upper, knee, lower, foot]),
    )
    leg_joints.push(leg_compound)
    children.push(leg_compound)
  }

  let root = CompoundNode::new(RigidTransform::identity(), 0, make_compound_shape(children))
  (root, leg_joints)
}

fn build_obstacle_rig() -> CompoundNode {
  let parts : Array[CompoundNode] = [
    CompoundNode::new(RigidTransform::new(Vec3::new(0.0, 0.0, 0.0), Quat::identity()), 100, BoxShape(Vec3::new(1.8, 0.6, 1.8))),
    CompoundNode::new(RigidTransform::new(Vec3::new(0.8, 0.9, 0.4), Quat::from_axis_angle(Vec3::new(0.0, 1.0, 0.0), 0.7)), 101, build_turret_mesh()),
    CompoundNode::new(RigidTransform::new(Vec3::new(-0.9, 0.7, -0.5), Quat::from_axis_angle(Vec3::new(1.0, 0.0, 0.0), 0.5)), 102, Capsule(0.8, 0.35)),
    CompoundNode::new(RigidTransform::new(Vec3::new(0.2, 1.4, -0.3), Quat::identity()), 103, build_wedge_hull(0.7, 0.5, 0.6)),
    CompoundNode::new(RigidTransform::new(Vec3::new(-0.4, 0.4, 1.1), Quat::identity()), 104, Sphere(0.55)),
  ]
  CompoundNode::new(RigidTransform::new(Vec3::new(1.8, -0.4, 0.3), Quat::identity()), 105, make_compound_shape(parts))
}

pub fn benchmark() -> UInt64 {
  let (rover, legs) = build_articulated_rover()
  let obstacle = build_obstacle_rig()
  let dispatch = make_dispatch()
  let stats = QueryStats::new()

  let mut ray_t_sum = 0.0
  let mut closest_d_sum = 0.0
  let mut collision_pen_sum = 0.0
  let mut collision_count = 0
  let mut mat_checksum = 0

  let frames = 24
  for frame = 0; frame < frames; frame = frame + 1 {
    let t = frame.to_double() * 0.14
    // Animate articulated legs & root rigid transforms
    for li = 0; li < legs.length(); li = li + 1 {
      let phase = if (li & 1) == 0 { t } else { -t }
      let swing = 0.45 * @math.sin(phase)
      let lx = if li < 2 { 1.0 } else { -1.0 }
      let lz = if (li & 1) == 0 { 0.95 } else { -0.95 }
      legs[li].local_xf = RigidTransform::new(
        Vec3::new(lx, -0.2 + 0.12 * @math.cos(phase), lz),
        Quat::from_axis_angle(Vec3::new(0.0, 0.0, 1.0), swing),
      )
    }

    let rover_xf = RigidTransform::new(
      Vec3::new(-1.5 + 0.16 * frame.to_double(), 0.3 * @math.sin(t), 0.25 * @math.cos(t)),
      Quat::from_axis_angle(Vec3::new(0.0, 1.0, 0.0), 0.12 * t),
    )
    let _ = sync_transform_cache(rover, rover_xf, frame)

    let obs_xf = RigidTransform::new(
      Vec3::new(1.2 - 0.04 * frame.to_double(), -0.5, 0.15 * @math.sin(0.5 * t)),
      Quat::from_axis_angle(Vec3::new(0.0, 1.0, 0.0), -0.2 * t),
    )
    let _ = sync_transform_cache(obstacle, obs_xf, frame)

    // 1. Raycast fan against transform-cached rover hierarchy
    for r = 0; r < 12; r = r + 1 {
      let ang = 2.0 * @math.PI * r.to_double() / 12.0
      let orig = Vec3::new(5.5 * @math.cos(ang), 0.4 + 0.4 * @math.sin(ang * 2.0), 5.5 * @math.sin(ang))
      let dir = rover_xf.pos.add(Vec3::new(0.0, -0.3, 0.0)).sub(orig).normalized()
      match raycast_compound(rover, orig, dir, 20.0, dispatch, stats) {
        Some(hit) => {
          ray_t_sum = ray_t_sum + hit.t + hit.normal.y
          mat_checksum = mat_checksum ^ (hit.material_id * (frame + 1))
        }
        None => ()
      }
    }

    // 2. Closest-point probes around composite rover
    for p = 0; p < 8; p = p + 1 {
      let pa = 2.0 * @math.PI * p.to_double() / 8.0 + 0.3 * t
      let qp = Vec3::new(2.8 * @math.cos(pa), -1.2 + 0.5 * @math.sin(pa), 2.8 * @math.sin(pa))
      let (d2, cp, _) = closest_point_compound(rover, qp, dispatch, stats, 1.0e20)
      closest_d_sum = closest_d_sum + d2.sqrt() + cp.x * 0.1 + cp.y * 0.1
    }

    // 3. Pairwise compound-vs-compound dual-BVH narrowphase
    let (hits, pen) = collide_compounds(rover, obstacle, dispatch, stats)
    collision_count = collision_count + hits
    collision_pen_sum = collision_pen_sum + pen
  }

  if stats.ray_hits <= 0 || stats.closest_queries <= 0 || collision_count <= 0 {
    abort("compound shape hierarchy did not register expected hits/queries/overlaps")
  }

  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = hash_mix(h, stats.bvh_visits.to_uint64())
  h = hash_mix(h, stats.leaf_evals.to_uint64())
  h = hash_mix(h, stats.ray_hits.to_uint64())
  h = hash_mix(h, stats.closest_queries.to_uint64())
  h = hash_mix(h, stats.pair_overlaps.to_uint64())
  h = hash_mix(h, collision_count.to_uint64())
  h = hash_mix(h, mat_checksum.to_uint64())
  h = hash_mix(h, quantize_f64(ray_t_sum, 10000.0))
  h = hash_mix(h, quantize_f64(closest_d_sum, 10000.0))
  h = hash_mix(h, quantize_f64(collision_pen_sum, 10000.0))
  h
}
