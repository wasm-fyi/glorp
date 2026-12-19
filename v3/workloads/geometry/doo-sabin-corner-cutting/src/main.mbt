// Benchmark entrypoint: Doo-Sabin Dual Biquadratic Face-Averaging Subdivision

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_f64(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 1000000.0).to_int64()
  fnv_u64(h, q.reinterpret_as_uint64())
}

// Regular dodecahedron (12 pentagonal faces, 20 vertices, 30 edges)
fn build_dodecahedron() -> DSMesh raise DualTopologyError {
  let phi = (1.0 + 5.0.sqrt()) / 2.0
  let inv = 1.0 / phi
  let raw : Array[Vec3] = [
    Vec3::new(1.0, 1.0, 1.0),
    Vec3::new(1.0, 1.0, -1.0),
    Vec3::new(1.0, -1.0, 1.0),
    Vec3::new(1.0, -1.0, -1.0),
    Vec3::new(-1.0, 1.0, 1.0),
    Vec3::new(-1.0, 1.0, -1.0),
    Vec3::new(-1.0, -1.0, 1.0),
    Vec3::new(-1.0, -1.0, -1.0),
    Vec3::new(0.0, inv, phi),
    Vec3::new(0.0, inv, -phi),
    Vec3::new(0.0, -inv, phi),
    Vec3::new(0.0, -inv, -phi),
    Vec3::new(inv, phi, 0.0),
    Vec3::new(inv, -phi, 0.0),
    Vec3::new(-inv, phi, 0.0),
    Vec3::new(-inv, -phi, 0.0),
    Vec3::new(phi, 0.0, inv),
    Vec3::new(phi, 0.0, -inv),
    Vec3::new(-phi, 0.0, inv),
    Vec3::new(-phi, 0.0, -inv),
  ]
  let pts : Array[Vec3] = Array(capacity=raw.length())
  for i = 0; i < raw.length(); i = i + 1 {
    let p = raw[i]
    let stretch = 1.0 + 0.12 * @math.sin(p.x * 1.7 + p.z * 0.9)
    pts.push(Vec3::new(p.x * stretch, p.y * 1.08, p.z))
  }
  let polys : Array[Array[Int]] = [
    [0, 8, 10, 2, 16],
    [0, 16, 17, 1, 12],
    [0, 12, 14, 4, 8],
    [8, 4, 18, 6, 10],
    [10, 6, 15, 13, 2],
    [2, 13, 3, 17, 16],
    [1, 17, 3, 11, 9],
    [1, 9, 5, 14, 12],
    [4, 14, 5, 19, 18],
    [6, 18, 19, 7, 15],
    [3, 13, 15, 7, 11],
    [5, 9, 11, 7, 19],
  ]
  DSMesh::from_polygons(pts, polys)
}

// Genus-1 L-profile extruded frame cage (mixed quads + L-shaped non-convex 6-gons)
fn build_toroidal_frame_cage() -> DSMesh raise DualTopologyError {
  let major_n = 6
  let minor_n = 4
  let pts : Array[Vec3] = Array(capacity=major_n * minor_n)
  let two_pi = 2.0 * @math.PI
  for i = 0; i < major_n; i = i + 1 {
    let u = two_pi * i.to_double() / major_n.to_double()
    let cu = @math.cos(u)
    let su = @math.sin(u)
    for j = 0; j < minor_n; j = j + 1 {
      let v = two_pi * j.to_double() / minor_n.to_double() + 0.15 * u
      let rr = 2.0 + 0.65 * @math.cos(v)
      let zz = 0.65 * @math.sin(v)
      pts.push(Vec3::new(rr * cu, rr * su, zz))
    }
  }
  let polys : Array[Array[Int]] = Array(capacity=major_n * minor_n)
  for i = 0; i < major_n; i = i + 1 {
    let ni = (i + 1) % major_n
    for j = 0; j < minor_n; j = j + 1 {
      let nj = (j + 1) % minor_n
      let a = i * minor_n + j
      let b = ni * minor_n + j
      let c = ni * minor_n + nj
      let d = i * minor_n + nj
      polys.push([a, b, c, d])
    }
  }
  DSMesh::from_polygons(pts, polys)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // Exercise Wasm 3.0 exception handling on an intentionally open non-closed face test
  let exn_check = try {
    let open_pts = [
      Vec3::new(0.0, 0.0, 0.0),
      Vec3::new(1.0, 0.0, 0.0),
      Vec3::new(0.0, 1.0, 0.0),
    ]
    let _ = DSMesh::from_polygons(open_pts, [[0, 1, 2]])
    0UL
  } catch {
    OpenBoundaryEdge(u, v) => (u * 31 + v + 7).to_uint64()
    CyclicRingBroken(v) => (v + 99).to_uint64()
  }
  if exn_check == 0UL {
    return 0xDEAD0001UL
  }
  h = fnv_u64(h, exn_check)

  // 1. Dodecahedron: 3 levels of Doo-Sabin subdivision
  let res1 = try {
    let mut dodeca = build_dodecahedron()
    let (ok0, e0, _) = dodeca.verify_closed_manifold()
    if !ok0 || e0 != 2 {
      return 0xDEAD0002UL
    }
    let mut acc = h
    for _lvl = 0; _lvl < 3; _lvl = _lvl + 1 {
      dodeca = subdivide_doo_sabin(dodeca)
      let (ok, euler, val4) = dodeca.verify_closed_manifold()
      // Dual property of Doo-Sabin: after 1 step, EVERY vertex has valence 4!
      if !ok || euler != 2 || val4 != dodeca.verts.length() {
        return 0xDEAD0003UL
      }
      let (area, vol) = mesh_area_and_volume(dodeca)
      acc = fnv_u64(acc, dodeca.verts.length().to_int64().reinterpret_as_uint64())
      acc = fnv_u64(acc, dodeca.faces.length().to_int64().reinterpret_as_uint64())
      acc = fnv_f64(acc, area)
      acc = fnv_f64(acc, vol)
    }
    let step = if dodeca.verts.length() > 96 { dodeca.verts.length() / 96 } else { 1 }
    for i = 0; i < dodeca.verts.length(); i = i + step {
      let p = dodeca.verts[i].pos
      acc = fnv_f64(acc, p.x)
      acc = fnv_f64(acc, p.y)
      acc = fnv_f64(acc, p.z)
    }
    acc
  } catch {
    _ => return 0xDEAD0004UL
  }
  h = res1

  // 2. Genus-1 toroidal cage: 3 levels of Doo-Sabin subdivision
  let res2 = try {
    let mut torus = build_toroidal_frame_cage()
    let (ok0, e0, _) = torus.verify_closed_manifold()
    if !ok0 || e0 != 0 {
      return 0xDEAD0005UL
    }
    let mut acc = h
    for _lvl = 0; _lvl < 3; _lvl = _lvl + 1 {
      torus = subdivide_doo_sabin(torus)
      let (ok, euler, val4) = torus.verify_closed_manifold()
      if !ok || euler != 0 || val4 != torus.verts.length() {
        return 0xDEAD0006UL
      }
      let (area, vol) = mesh_area_and_volume(torus)
      acc = fnv_u64(acc, torus.verts.length().to_int64().reinterpret_as_uint64())
      acc = fnv_f64(acc, area)
      acc = fnv_f64(acc, vol)
    }
    acc
  } catch {
    _ => return 0xDEAD0007UL
  }
  h = res2

  let buf = Buffer()
  buf.write_uint64_le(h)
  let b = buf.to_bytes()
  for i = 0; i < b.length(); i = i + 1 {
    h = fnv_u64(h, b[i].to_uint64())
  }
  h
}
