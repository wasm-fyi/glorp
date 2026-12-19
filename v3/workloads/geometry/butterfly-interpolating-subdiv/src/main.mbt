// Benchmark entrypoint for Modified Zorin-Schroder Butterfly subdivision

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_f64(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 1000000.0).to_int64()
  fnv_u64(h, q.reinterpret_as_uint64())
}

// Build a closed manifold cage with extraordinary vertices (valences 4, 5, 6, 7, 8)
// by building an icosahedron and applying one split + asymmetric quad-diagonal flips.
fn build_extraordinary_cage() -> ButterflyMesh {
  let t = (1.0 + 5.0.sqrt()) / 2.0
  let raw_pts : Array[Vec3] = [
    Vec3::new(-1.0, t, 0.0),
    Vec3::new(1.0, t, 0.0),
    Vec3::new(-1.0, -t, 0.0),
    Vec3::new(1.0, -t, 0.0),
    Vec3::new(0.0, -1.0, t),
    Vec3::new(0.0, 1.0, t),
    Vec3::new(0.0, -1.0, -t),
    Vec3::new(0.0, 1.0, -t),
    Vec3::new(t, 0.0, -1.0),
    Vec3::new(t, 0.0, 1.0),
    Vec3::new(-t, 0.0, -1.0),
    Vec3::new(-t, 0.0, 1.0),
  ]
  let pts : Array[Vec3] = Array(capacity=raw_pts.length())
  for i = 0; i < raw_pts.length(); i = i + 1 {
    let p = raw_pts[i]
    let len = p.norm()
    let r = 1.0 + 0.14 * @math.sin(p.x * 2.1 + p.y * 1.3)
    pts.push(p.scale(r / len))
  }

  let tris : Array[(Int, Int, Int)] = [
    (0, 11, 5),
    (0, 5, 1),
    (0, 1, 7),
    (0, 7, 10),
    (0, 10, 11),
    (1, 5, 9),
    (5, 11, 4),
    (11, 10, 2),
    (10, 7, 6),
    (7, 1, 8),
    (3, 9, 4),
    (3, 4, 2),
    (3, 2, 6),
    (3, 6, 8),
    (3, 8, 9),
    (4, 9, 5),
    (2, 4, 11),
    (6, 2, 10),
    (8, 6, 7),
    (9, 8, 1),
  ]
  // Subdivide 1-to-3 on selected triangles? Better: split 3 disjoint triangles at their centroids
  // to create valence-3 vertices and boost neighbor valences to 7 and 8!
  let split_faces = [0, 3, 12]
  let new_tris : Array[(Int, Int, Int)] = Array()
  for fi = 0; fi < tris.length(); fi = fi + 1 {
    let (a, b, c) = tris[fi]
    let mut is_split = false
    for s = 0; s < split_faces.length(); s = s + 1 {
      if split_faces[s] == fi {
        is_split = true
      }
    }
    if is_split {
      let c_pos = pts[a].add(pts[b]).add(pts[c]).scale(1.0 / 3.0)
      let len = c_pos.norm()
      let cid = pts.length()
      pts.push(c_pos.scale(1.12 / len))
      new_tris.push((a, b, cid))
      new_tris.push((b, c, cid))
      new_tris.push((c, a, cid))
    } else {
      new_tris.push((a, b, c))
    }
  }
  ButterflyMesh::from_indexed(pts, new_tris)
}

// Build an open hyperbolic saddle patch with boundaries to exercise boundary Butterfly stencils
fn build_open_saddle_patch(nx : Int, ny : Int) -> ButterflyMesh {
  let pts : Array[Vec3] = Array(capacity=(nx + 1) * (ny + 1))
  for j = 0; j <= ny; j = j + 1 {
    let v = (j.to_double() / ny.to_double()) * 2.0 - 1.0
    for i = 0; i <= nx; i = i + 1 {
      let u = (i.to_double() / nx.to_double()) * 2.0 - 1.0
      let z = 0.35 * (u * u - v * v) + 0.08 * @math.cos(u * 3.0) * @math.sin(v * 2.0)
      pts.push(Vec3::new(u, v, z))
    }
  }
  let tris : Array[(Int, Int, Int)] = Array(capacity=nx * ny * 2)
  let stride = nx + 1
  for j = 0; j < ny; j = j + 1 {
    for i = 0; i < nx; i = i + 1 {
      let a = j * stride + i
      let b = a + 1
      let c = a + stride
      let d = c + 1
      if (i + j) % 2 == 0 {
        tris.push((a, b, d))
        tris.push((a, d, c))
      } else {
        tris.push((a, b, c))
        tris.push((b, d, c))
      }
    }
  }
  ButterflyMesh::from_indexed(pts, tris)
}

fn verify_interpolation(orig : ButterflyMesh, refined : ButterflyMesh) -> Bool {
  for i = 0; i < orig.verts.length(); i = i + 1 {
    let d = orig.verts[i].pos.sub(refined.verts[i].pos).norm()
    if d > 1.0e-12 {
      return false
    }
  }
  true
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Closed extraordinary manifold cage: 3 levels of Modified Butterfly subdivision
  let mut closed = build_extraordinary_cage()
  let base_closed_verts = closed.verts.length()
  let (ok0, euler0) = closed.verify_invariants()
  if !ok0 || euler0 != 2 {
    return 0xDEAD0001UL
  }
  h = fnv_u64(h, euler0.to_int64().reinterpret_as_uint64())

  for lvl = 0; lvl < 3; lvl = lvl + 1 {
    let prev = closed
    closed = subdivide_butterfly(prev)
    let (ok, euler) = closed.verify_invariants()
    if !ok || euler != 2 {
      return 0xDEAD0002UL
    }
    if !verify_interpolation(prev, closed) {
      return 0xDEAD0003UL
    }
    h = fnv_u64(h, closed.verts.length().to_int64().reinterpret_as_uint64())
    h = fnv_u64(h, closed.faces.length().to_int64().reinterpret_as_uint64())
    h = fnv_f64(h, closed.surface_area())
  }

  // Verify original control vertices remain interpolated after 3 levels
  let orig_closed = build_extraordinary_cage()
  for i = 0; i < base_closed_verts; i = i + 1 {
    if orig_closed.verts[i].pos.sub(closed.verts[i].pos).norm() > 1.0e-12 {
      return 0xDEAD0004UL
    }
  }

  // Hash sampled vertex coordinates and valences
  let step_c = if closed.verts.length() > 128 {
    closed.verts.length() / 128
  } else {
    1
  }
  for i = 0; i < closed.verts.length(); i = i + step_c {
    let p = closed.verts[i].pos
    h = fnv_f64(h, p.x)
    h = fnv_f64(h, p.y)
    h = fnv_f64(h, p.z)
    h = fnv_u64(h, closed.verts[i].valence().to_int64().reinterpret_as_uint64())
  }

  // 2. Open saddle patch with boundaries: 3 levels of Butterfly subdivision
  let mut patch = build_open_saddle_patch(5, 5)
  let (ok_p0, euler_p0) = patch.verify_invariants()
  if !ok_p0 || euler_p0 != 1 {
    return 0xDEAD0005UL
  }
  for lvl = 0; lvl < 3; lvl = lvl + 1 {
    let prev = patch
    patch = subdivide_butterfly(prev)
    let (ok, euler) = patch.verify_invariants()
    if !ok || euler != 1 {
      return 0xDEAD0006UL
    }
    if !verify_interpolation(prev, patch) {
      return 0xDEAD0007UL
    }
    h = fnv_u64(h, patch.verts.length().to_int64().reinterpret_as_uint64())
    h = fnv_f64(h, patch.surface_area())
  }

  let buf = @buffer.new(size_hint=64)
  buf.write_uint64_le(h)
  let b = buf.to_bytes()
  for i = 0; i < b.length(); i = i + 1 {
    h = fnv_u64(h, b[i].to_uint64())
  }
  h
}
