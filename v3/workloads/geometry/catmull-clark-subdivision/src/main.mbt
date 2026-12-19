// Benchmark entrypoint: Catmull-Clark Semi-Sharp Subdivision & Limit Surface Evaluation

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_f64(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 1000000.0).to_int64()
  fnv_u64(h, q.reinterpret_as_uint64())
}

// Closed genus-1 square torus with non-uniform twisted cross-sections and semi-sharp crease rings
fn build_creased_torus_cage() -> CCMesh {
  let major_n = 6
  let minor_n = 4
  let positions : Array[Vec3] = Array(capacity=major_n * minor_n)
  let two_pi = 2.0 * @math.PI

  for i = 0; i < major_n; i = i + 1 {
    let u = two_pi * i.to_double() / major_n.to_double()
    let cu = @math.cos(u)
    let su = @math.sin(u)
    let twist = 0.25 * u
    for j = 0; j < minor_n; j = j + 1 {
      let v = two_pi * j.to_double() / minor_n.to_double() + twist
      let r_minor = 0.75 + 0.15 * @math.cos(2.0 * u)
      let r_major = 2.2
      let rr = r_major + r_minor * @math.cos(v)
      let z = r_minor * @math.sin(v)
      positions.push(Vec3::new(rr * cu, rr * su, z))
    }
  }

  let polys : Array[Array[Int]] = Array(capacity=major_n * minor_n)
  let creases : @hashmap.HashMap[UInt64, Double] = @hashmap.HashMap([], capacity=64)

  for i = 0; i < major_n; i = i + 1 {
    let ni = (i + 1) % major_n
    for j = 0; j < minor_n; j = j + 1 {
      let nj = (j + 1) % minor_n
      let v00 = i * minor_n + j
      let v10 = ni * minor_n + j
      let v11 = ni * minor_n + nj
      let v01 = i * minor_n + nj
      polys.push([v00, v10, v11, v01])

      // Sharp ridge along j == 0 loop (sharpness 3.2), semi-sharp along j == 2 (sharpness 1.4)
      if j == 0 {
        creases.set(undirected_edge_key(v00, v10), 3.2)
      } else if j == 2 {
        creases.set(undirected_edge_key(v00, v10), 1.4)
      }
      // Cross-rib crease at i == 0
      if i == 0 {
        creases.set(undirected_edge_key(v00, v01), 2.1)
      }
    }
  }
  CCMesh::from_polygons(positions, polys, creases)
}

// Closed genus-0 mixed ngon cage: beveled pentagonal prism with pentagons, quads, triangles & sharp corners
fn build_beveled_pentagonal_cage() -> CCMesh {
  let positions : Array[Vec3] = Array()
  let two_pi = 2.0 * @math.PI
  // Bottom pentagon (0..4), mid lower ring (5..9), mid upper ring (10..14), top pentagon (15..19)
  let radii = [1.0, 1.45, 1.35, 0.85]
  let zs = [-1.2, -0.45, 0.55, 1.25]
  for layer = 0; layer < 4; layer = layer + 1 {
    let r = radii[layer]
    let z = zs[layer]
    let phase = layer.to_double() * 0.18
    for k = 0; k < 5; k = k + 1 {
      let ang = two_pi * k.to_double() / 5.0 + phase
      let wobble = 1.0 + 0.08 * @math.sin(ang * 2.0 + layer.to_double())
      positions.push(Vec3::new(r * wobble * @math.cos(ang), r * wobble * @math.sin(ang), z))
    }
  }
  // Apex vertex 20 for triangulating one side cap
  positions.push(Vec3::new(0.0, 0.0, 1.72))

  let polys : Array[Array[Int]] = Array()
  let creases : @hashmap.HashMap[UInt64, Double] = @hashmap.HashMap([], capacity=64)

  // Bottom pentagon face (CCW when viewed from outside -z: reverse order 4,3,2,1,0)
  polys.push([4, 3, 2, 1, 0])
  // Side quads for layers 0->1 and 1->2 and 2->3
  for layer = 0; layer < 3; layer = layer + 1 {
    let b0 = layer * 5
    let b1 = (layer + 1) * 5
    for k = 0; k < 5; k = k + 1 {
      let nk = (k + 1) % 5
      polys.push([b0 + k, b0 + nk, b1 + nk, b1 + k])
    }
  }
  // Top star: 5 triangles meeting at apex 20
  for k = 0; k < 5; k = k + 1 {
    let nk = (k + 1) % 5
    polys.push([15 + k, 15 + nk, 20])
  }

  // Crease the bottom pentagon perimeter (sharp = 2.6) and upper shoulder (semi-sharp = 1.5)
  for k = 0; k < 5; k = k + 1 {
    let nk = (k + 1) % 5
    creases.set(undirected_edge_key(k, nk), 2.6)
    creases.set(undirected_edge_key(10 + k, 10 + nk), 1.5)
    creases.set(undirected_edge_key(5 + k, 10 + k), 0.75)
  }

  CCMesh::from_polygons(positions, polys, creases)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Genus-1 creased torus: 3 Catmull-Clark levels
  let mut torus = build_creased_torus_cage()
  let (ok_t0, e_t0, _, cr_t0) = torus.verify_invariants()
  if !ok_t0 || e_t0 != 0 || cr_t0 == 0 {
    return 0xDEAD0001UL
  }
  h = fnv_u64(h, cr_t0.to_int64().reinterpret_as_uint64())

  for lvl = 0; lvl < 3; lvl = lvl + 1 {
    torus = subdivide_catmull_clark(torus)
    let (ok, euler, quads, creases) = torus.verify_invariants()
    if !ok || euler != 0 || quads != torus.faces.length() {
      return 0xDEAD0002UL
    }
    h = fnv_u64(h, torus.verts.length().to_int64().reinterpret_as_uint64())
    h = fnv_u64(h, creases.to_int64().reinterpret_as_uint64())
    h = fnv_f64(h, mesh_surface_area(torus))
    h = fnv_f64(h, mesh_signed_volume(torus))
  }

  let torus_limits = evaluate_limit_samples(torus)
  let t_step = if torus_limits.length() > 96 {
    torus_limits.length() / 96
  } else {
    1
  }
  for i = 0; i < torus_limits.length(); i = i + t_step {
    let s = torus_limits[i]
    h = fnv_f64(h, s.pos.x)
    h = fnv_f64(h, s.pos.y)
    h = fnv_f64(h, s.pos.z)
    h = fnv_f64(h, s.normal.x)
    h = fnv_f64(h, s.normal.y)
    h = fnv_f64(h, s.normal.z)
  }

  // 2. Genus-0 mixed ngon beveled cage: 3 Catmull-Clark levels
  let mut cage = build_beveled_pentagonal_cage()
  let (ok_c0, e_c0, _, _) = cage.verify_invariants()
  if !ok_c0 || e_c0 != 2 {
    return 0xDEAD0003UL
  }
  for lvl = 0; lvl < 3; lvl = lvl + 1 {
    cage = subdivide_catmull_clark(cage)
    let (ok, euler, quads, creases) = cage.verify_invariants()
    if !ok || euler != 2 || quads != cage.faces.length() {
      return 0xDEAD0004UL
    }
    h = fnv_u64(h, cage.verts.length().to_int64().reinterpret_as_uint64())
    h = fnv_u64(h, creases.to_int64().reinterpret_as_uint64())
    h = fnv_f64(h, mesh_surface_area(cage))
    h = fnv_f64(h, mesh_signed_volume(cage))
  }

  let cage_limits = evaluate_limit_samples(cage)
  let c_step = if cage_limits.length() > 96 {
    cage_limits.length() / 96
  } else {
    1
  }
  for i = 0; i < cage_limits.length(); i = i + c_step {
    let s = cage_limits[i]
    h = fnv_f64(h, s.pos.x)
    h = fnv_f64(h, s.pos.y)
    h = fnv_f64(h, s.pos.z)
    h = fnv_u64(h, s.valence.to_int64().reinterpret_as_uint64())
  }

  let buf = Buffer()
  buf.write_uint64_le(h)
  let b = buf.to_bytes()
  for i = 0; i < b.length(); i = i + 1 {
    h = fnv_u64(h, b[i].to_uint64())
  }
  h
}
