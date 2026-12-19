// Benchmark entrypoint: DCEL Half-Edge Manifold Euler Operator Kernel

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_f64(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 1000000.0).to_int64()
  fnv_u64(h, q.reinterpret_as_uint64())
}

// Build a 3-section square prism (genus 0) with clean opposite end quads for handle bridging
fn build_prism_cage() -> HEMesh {
  let pts : Array[Vec3] = [
    // Layer 0 (z = -2)
    Vec3::new(-1.0, -1.0, -2.0),
    Vec3::new(1.0, -1.0, -2.0),
    Vec3::new(1.0, 1.0, -2.0),
    Vec3::new(-1.0, 1.0, -2.0),
    // Layer 1 (z = 0)
    Vec3::new(-1.2, -1.2, 0.0),
    Vec3::new(1.2, -1.2, 0.0),
    Vec3::new(1.2, 1.2, 0.0),
    Vec3::new(-1.2, 1.2, 0.0),
    // Layer 2 (z = 2)
    Vec3::new(-1.0, -1.0, 2.0),
    Vec3::new(1.0, -1.0, 2.0),
    Vec3::new(1.0, 1.0, 2.0),
    Vec3::new(-1.0, 1.0, 2.0),
  ]
  let polys : Array[Array[Int]] = [
    // Face 0: bottom quad (normal -Z)
    [3, 2, 1, 0],
    // Face 1: top quad (normal +Z)
    [8, 9, 10, 11],
    // Side quads layer 0->1
    [0, 1, 5, 4],
    [1, 2, 6, 5],
    [2, 3, 7, 6],
    [3, 0, 4, 7],
    // Side quads layer 1->2
    [4, 5, 9, 8],
    [5, 6, 10, 9],
    [6, 7, 11, 10],
    [7, 4, 8, 11],
  ]
  build_from_polys(pts, polys)
}

fn tri_min_angle_cos(a : Vec3, b : Vec3, c : Vec3) -> Double {
  let e0 = b.sub(a)
  let e1 = c.sub(b)
  let e2 = a.sub(c)
  let l0 = e0.norm()
  let l1 = e1.norm()
  let l2 = e2.norm()
  if l0 < 1.0e-12 || l1 < 1.0e-12 || l2 < 1.0e-12 {
    return 1.0
  }
  let c0 = -e0.dot(e2) / (l0 * l2)
  let c1 = -e1.dot(e0) / (l1 * l0)
  let c2 = -e2.dot(e1) / (l2 * l1)
  let m01 = if c0 > c1 { c0 } else { c1 }
  if m01 > c2 { m01 } else { c2 }
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let mesh = build_prism_cage()
  let (ok0, v0, e0, f0) = mesh.verify_manifold(0)
  if !ok0 {
    return 0xDEAD0001UL
  }
  h = fnv_u64(h, (v0 * 1000 + e0 * 10 + f0).to_uint64())

  // 1. Exercise MEV + KEV round-trip on a side quad vertex
  let side_he1 = mesh.faces[2].edge.unwrap()
  let side_he2 = side_he1.prev.unwrap().twin.unwrap()
  let (v_new, e_mev) = match euler_mev(mesh, side_he1, side_he2, Vec3::new(-0.9, -1.4, -1.8)) {
    Some(pair) => pair
    None => return 0xDEAD0002UL
  }
  let (ok_mev, v1, e1, f1) = mesh.verify_manifold(0)
  if !ok_mev || v1 != v0 + 1 || e1 != e0 + 1 || f1 != f0 {
    return 0xDEAD0003UL
  }
  let _ = v_new
  // Undo via KEV and verify exact state return
  if !euler_kev(e_mev) {
    return 0xDEAD0004UL
  }
  let (ok_kev, v2, e2, f2) = mesh.verify_manifold(0)
  if !ok_kev || v2 != v0 || e2 != e0 || f2 != f0 {
    return 0xDEAD0005UL
  }

  // 2. Exercise MEF + KEF round-trip, then triangulate all side quads (keeping faces 0 and 1 as quads for bridging)
  let side_h1 = mesh.faces[2].edge.unwrap()
  let side_h2 = side_h1.next.unwrap().next.unwrap()
  let diag = match euler_mef(mesh, side_h1, side_h2) {
    Some(d) => d
    None => return 0xDEAD0006UL
  }
  let (ok_mef, _, _, _) = mesh.verify_manifold(0)
  if !ok_mef {
    return 0xDEAD0007UL
  }
  if !euler_kef(diag) {
    return 0xDEAD0008UL
  }
  let (ok_kef, v3, e3, f3) = mesh.verify_manifold(0)
  if !ok_kef || v3 != v0 || e3 != e0 || f3 != f0 {
    return 0xDEAD0009UL
  }

  // 3. Bridge bottom quad (face 0) and top quad (face 1) to create a genus-1 torus (Euler = 0)!
  let ha = mesh.faces[0].edge.unwrap()
  let hb = mesh.faces[1].edge.unwrap()
  if !euler_bridge_faces(mesh, ha, hb) {
    return 0xDEAD000AUL
  }
  let (ok_g1, vg1, eg1, fg1) = mesh.verify_manifold(1)
  if !ok_g1 {
    return 0xDEAD000BUL
  }
  h = fnv_u64(h, (vg1 * 10000 + eg1 * 100 + fg1).to_uint64())

  // 4. Triangulate all remaining quad faces using euler_mef
  let snap_faces = mesh.faces.length()
  for fi = 0; fi < snap_faces; fi = fi + 1 {
    let f = mesh.faces[fi]
    if !f.alive {
      continue
    }
    while f.degree() > 3 {
      let s1 = f.edge.unwrap()
      let s2 = s1.next.unwrap().next.unwrap()
      match euler_mef(mesh, s1, s2) {
        Some(_) => ()
        None => return 0xDEAD000CUL
      }
    }
  }
  let (ok_tri, vt, et, ft) = mesh.verify_manifold(1)
  if !ok_tri {
    return 0xDEAD000DUL
  }
  h = fnv_u64(h, (vt * 10000 + et * 100 + ft).to_uint64())

  // 5. Perform 3 rounds of edge_split + Delaunay-like edge_flip on the genus-1 triangle mesh
  for round = 0; round < 3; round = round + 1 {
    let cur_edges = mesh.edges.length()
    let mut split_count = 0
    for ei = 0; ei < cur_edges; ei = ei + 1 {
      let e = mesh.edges[ei]
      if !e.alive {
        continue
      }
      let tw = e.twin.unwrap()
      if e.id < tw.id && (ei + round) % 3 == 0 {
        match euler_edge_split(mesh, e) {
          Some(vm) => {
            // Slight radial perturbation for non-trivial geometry
            let len = vm.pos.norm()
            if len > 1.0e-9 {
              vm.pos = vm.pos.add(Vec3::new(0.03 * @math.sin(len), 0.02 * @math.cos(len), 0.0))
            }
            split_count += 1
          }
          None => ()
        }
      }
    }
    let (ok_s, vs, es, fs) = mesh.verify_manifold(1)
    if !ok_s || split_count == 0 {
      return 0xDEAD000EUL
    }
    h = fnv_u64(h, (vs * 10000 + es * 100 + fs).to_uint64())

    // Delaunay edge flips improving worst triangle cosine
    let mut flip_count = 0
    for ei = 0; ei < mesh.edges.length(); ei = ei + 1 {
      let e = mesh.edges[ei]
      if !e.alive {
        continue
      }
      let tw = e.twin.unwrap()
      if e.id > tw.id {
        continue
      }
      let a = e.vert.pos
      let b = tw.vert.pos
      let c = e.prev.unwrap().vert.pos
      let d = tw.prev.unwrap().vert.pos
      let cur_worst = {
        let c1 = tri_min_angle_cos(a, b, c)
        let c2 = tri_min_angle_cos(b, a, d)
        if c1 > c2 { c1 } else { c2 }
      }
      let new_worst = {
        let c1 = tri_min_angle_cos(d, c, a)
        let c2 = tri_min_angle_cos(c, d, b)
        if c1 > c2 { c1 } else { c2 }
      }
      if new_worst + 1.0e-4 < cur_worst {
        if euler_edge_flip(e) {
          flip_count += 1
        }
      }
    }
    let (ok_fl, _, _, _) = mesh.verify_manifold(1)
    if !ok_fl {
      return 0xDEAD000FUL
    }
    h = fnv_u64(h, flip_count.to_uint64())
  }

  // 6. Perform manifold edge collapses on a subset of edges and verify invariants
  let mut collapse_count = 0
  for ei = 0; ei < mesh.edges.length() && collapse_count < 16; ei = ei + 1 {
    let e = mesh.edges[ei]
    if !e.alive {
      continue
    }
    if ei % 5 == 0 && euler_edge_collapse(e) {
      collapse_count += 1
    }
  }
  let (ok_col, vc, ec, fc) = mesh.verify_manifold(1)
  if !ok_col || collapse_count == 0 {
    return 0xDEAD0010UL
  }
  h = fnv_u64(h, (vc * 10000 + ec * 100 + fc).to_uint64())

  for i = 0; i < mesh.verts.length(); i = i + 1 {
    let v = mesh.verts[i]
    if v.alive {
      h = fnv_f64(h, v.pos.x)
      h = fnv_f64(h, v.pos.y)
      h = fnv_f64(h, v.pos.z)
      h = fnv_u64(h, v.valence().to_uint64())
    }
  }
  h
}
