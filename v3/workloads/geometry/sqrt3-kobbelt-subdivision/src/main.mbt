fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_f64_q(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 100000.0).round().to_int64()
  fnv_mix(h, q.reinterpret_as_uint64())
}

fn make_icosahedron() -> SubdivMesh {
  let phi = (1.0 + 5.0.sqrt()) * 0.5
  let raw : Array[(Double, Double, Double)] = [
    (-1.0, phi, 0.0),
    (1.0, phi, 0.0),
    (-1.0, -phi, 0.0),
    (1.0, -phi, 0.0),
    (0.0, -1.0, phi),
    (0.0, 1.0, phi),
    (0.0, -1.0, -phi),
    (0.0, 1.0, -phi),
    (phi, 0.0, -1.0),
    (phi, 0.0, 1.0),
    (-phi, 0.0, -1.0),
    (-phi, 0.0, 1.0),
  ]
  let coords : Array[(Double, Double, Double)] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let (x, y, z) = raw[i]
    let len = (x * x + y * y + z * z).sqrt()
    coords.push((x / len, y / len, z / len))
  }
  let tris = [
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
  SubdivMesh::from_indexed(coords, tris)
}

fn make_torus_mesh(nu : Int, nv : Int) -> SubdivMesh {
  let coords : Array[(Double, Double, Double)] = []
  let big_r = 2.0
  let small_r = 0.75
  for iu = 0; iu < nu; iu = iu + 1 {
    let u = 2.0 * @math.PI * iu.to_double() / nu.to_double()
    let cu = @math.cos(u)
    let su = @math.sin(u)
    for iv = 0; iv < nv; iv = iv + 1 {
      let v = 2.0 * @math.PI * iv.to_double() / nv.to_double()
      let cv = @math.cos(v)
      let sv = @math.sin(v)
      let rr = big_r + small_r * cv
      coords.push((rr * cu, rr * su, small_r * sv))
    }
  }
  let tris : Array[(Int, Int, Int)] = []
  for iu = 0; iu < nu; iu = iu + 1 {
    let iu1 = (iu + 1) % nu
    for iv = 0; iv < nv; iv = iv + 1 {
      let iv1 = (iv + 1) % nv
      let a = iu * nv + iv
      let b = iu1 * nv + iv
      let c = iu1 * nv + iv1
      let d = iu * nv + iv1
      tris.push((a, b, c))
      tris.push((a, c, d))
    }
  }
  SubdivMesh::from_indexed(coords, tris)
}

fn hash_subdiv_mesh(h_in : UInt64, mesh : SubdivMesh) -> UInt64 {
  let mut h = fnv_mix(h_in, mesh.verts.length().to_uint64())
  h = fnv_mix(h, mesh.edges.length().to_uint64())
  h = fnv_mix(h, mesh.faces.length().to_uint64())
  let (vol, area) = mesh_volume_and_area(mesh)
  h = hash_f64_q(h, vol)
  h = hash_f64_q(h, area)
  for i = 0; i < mesh.verts.length(); i = i + 1 {
    let v = mesh.verts[i]
    h = hash_f64_q(h, v.x)
    h = hash_f64_q(h, v.y)
    h = hash_f64_q(h, v.z)
  }
  for i = 0; i < mesh.faces.length(); i = i + 1 {
    let f = mesh.faces[i]
    let e0 = f3_edge(f)
    let e1 = he3_next(e0)
    let e2 = he3_next(e1)
    h = fnv_mix(h, e0.origin.id.to_uint64())
    h = fnv_mix(h, e1.origin.id.to_uint64())
    h = fnv_mix(h, e2.origin.id.to_uint64())
  }
  h
}

pub fn benchmark() -> UInt64 {
  // 1. Sphere genus-0 icosahedron: 20 -> 60 -> 180 -> 540 -> 1620 faces
  let ico = make_icosahedron()
  for _s = 0; _s < 4; _s = _s + 1 {
    kobbelt_sqrt3_step(ico)
    if !ico.verify_manifold() {
      return 0UL
    }
  }
  // Euler check V - E + F == 2
  let e_ico = ico.edges.length() / 2
  if ico.verts.length() - e_ico + ico.faces.length() != 2 {
    return 0UL
  }
  if ico.faces.length() != 1620 {
    return 0UL
  }

  // 2. Genus-1 torus: 32 -> 96 -> 288 -> 864 faces
  let torus = make_torus_mesh(4, 4)
  for _s = 0; _s < 3; _s = _s + 1 {
    kobbelt_sqrt3_step(torus)
    if !torus.verify_manifold() {
      return 0UL
    }
  }
  // Euler check V - E + F == 0
  let e_tor = torus.edges.length() / 2
  if torus.verts.length() - e_tor + torus.faces.length() != 0 {
    return 0UL
  }
  if torus.faces.length() != 864 {
    return 0UL
  }

  let mut h = 14695981039346656037UL
  h = hash_subdiv_mesh(h, ico)
  h = hash_subdiv_mesh(h, torus)
  h
}
