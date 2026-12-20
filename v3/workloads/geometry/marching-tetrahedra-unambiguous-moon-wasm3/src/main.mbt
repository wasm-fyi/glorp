fn fnv1a64(h_in : UInt64, v : UInt64) -> UInt64 {
  let mut h = h_in
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  for mode = 0; mode < 3; mode = mode + 1 {
    let mesh = march_tetrahedra(mode, 0.0)
    let nv = mesh.verts.length()
    let nf = mesh.tris.length() / 3
    if nv == 0 || nf == 0 {
      return 0xDEAD0001UL
    }

    let (is_manifold, num_edges, euler, area, vol) = check_manifold_and_measure(mesh)
    if !is_manifold {
      return 0xDEAD0002UL
    }
    if mode == 0 && euler != 2 {
      return 0xDEAD0003UL
    }
    if mode == 1 && euler != 0 {
      return 0xDEAD0004UL
    }
    if area <= 0.0 || vol <= 0.0 {
      return 0xDEAD0005UL
    }

    h = fnv1a64(h, nv.to_uint64())
    h = fnv1a64(h, num_edges.to_uint64())
    h = fnv1a64(h, nf.to_uint64())
    h = fnv1a64(h, euler.to_uint64())
    h = fnv1a64(h, (area * 1024.0).to_int().to_uint64())
    h = fnv1a64(h, (vol * 1024.0).to_int().to_uint64())

    for i = 0; i < nv; i = i + 16 {
      let p = mesh.verts[i]
      let qx = (p.x * 1024.0).to_int().to_uint64()
      let qy = (p.y * 1024.0).to_int().to_uint64()
      let qz = (p.z * 1024.0).to_int().to_uint64()
      h = fnv1a64(h, (qx << 32) ^ (qy << 16) ^ qz)
    }
  }

  h
}
