fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_f64_q(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 10000.0).round().to_int64()
  fnv_mix(h, q.reinterpret_as_uint64())
}

fn hash_skeleton(h_in : UInt64, skel : StraightSkeleton) -> UInt64 {
  let mut h = fnv_mix(h_in, skel.nodes.length().to_uint64())
  h = fnv_mix(h, skel.arcs.length().to_uint64())
  h = fnv_mix(h, skel.mgraph.motorcycles.length().to_uint64())
  for i = 0; i < skel.mgraph.motorcycles.length(); i = i + 1 {
    let m = skel.mgraph.motorcycles[i]
    h = hash_f64_q(h, m.crash_time)
    h = hash_f64_q(h, m.crash_pt.x)
    h = hash_f64_q(h, m.crash_pt.y)
  }
  for i = 0; i < skel.nodes.length(); i = i + 1 {
    let n = skel.nodes[i]
    h = hash_f64_q(h, n.pos.x)
    h = hash_f64_q(h, n.pos.y)
    h = hash_f64_q(h, n.height)
  }
  for i = 0; i < skel.arcs.length(); i = i + 1 {
    let a = skel.arcs[i]
    h = fnv_mix(h, a.u.to_uint64())
    h = fnv_mix(h, a.v.to_uint64())
  }
  h
}

/// Case 1: Asymmetric L-wing architectural roof footprint
fn poly_l_wing() -> Array[Array[Vec2]] {
  [
    [
      vec2(0.0, 0.0),
      vec2(36.0, 0.0),
      vec2(36.0, 14.0),
      vec2(16.0, 14.0),
      vec2(16.0, 32.0),
      vec2(0.0, 32.0),
    ],
  ]
}

/// Case 2: U-courtyard building with inner CW courtyard hole and angled bay
fn poly_courtyard() -> Array[Array[Vec2]] {
  let outer = [
    vec2(0.0, 0.0),
    vec2(60.0, 0.0),
    vec2(60.0, 44.0),
    vec2(40.0, 44.0),
    vec2(40.0, 24.0),
    vec2(20.0, 24.0),
    vec2(20.0, 44.0),
    vec2(0.0, 44.0),
  ]
  // CW hole in bottom wing
  let hole = [
    vec2(24.0, 6.0),
    vec2(24.0, 14.0),
    vec2(36.0, 14.0),
    vec2(36.0, 6.0),
  ]
  [outer, hole]
}

/// Case 3: 8-pointed asymmetric star polygon with deep reflex notches
fn poly_star() -> Array[Array[Vec2]] {
  let ring : Array[Vec2] = []
  let n = 8
  for i = 0; i < n * 2; i = i + 1 {
    let a = @math.PI * i.to_double() / n.to_double()
    let r = if i % 2 == 0 {
      30.0 + 3.0 * @math.cos(2.0 * a)
    } else {
      13.0 + 1.5 * @math.sin(3.0 * a)
    }
    ring.push(vec2(r * @math.cos(a), r * @math.sin(a)))
  }
  [ring]
}

/// Case 4: Jagged stepped floorplan with diagonal chamfer
fn poly_floorplan() -> Array[Array[Vec2]] {
  [
    [
      vec2(0.0, 0.0),
      vec2(50.0, 0.0),
      vec2(58.0, 8.0),
      vec2(58.0, 24.0),
      vec2(42.0, 24.0),
      vec2(42.0, 38.0),
      vec2(22.0, 38.0),
      vec2(22.0, 26.0),
      vec2(10.0, 26.0),
      vec2(10.0, 36.0),
      vec2(0.0, 36.0),
    ],
  ]
}

pub fn benchmark() -> UInt64 {
  let s1 = build_straight_skeleton(poly_l_wing())
  let s2 = build_straight_skeleton(poly_courtyard())
  let s3 = build_straight_skeleton(poly_star())
  let s4 = build_straight_skeleton(poly_floorplan())

  if s1.arcs.length() < 6 || s2.arcs.length() < 10 || s3.arcs.length() < 16 || s4.arcs.length() < 10 {
    return 0UL
  }
  // Verify motorcycle traces ran on reflex vertices
  if s1.mgraph.motorcycles.length() == 0 ||
    s2.mgraph.motorcycles.length() < 2 ||
    s3.mgraph.motorcycles.length() < 8 {
    return 0UL
  }

  let mut h = 14695981039346656037UL
  h = hash_skeleton(h, s1)
  h = hash_skeleton(h, s2)
  h = hash_skeleton(h, s3)
  h = hash_skeleton(h, s4)
  h
}
