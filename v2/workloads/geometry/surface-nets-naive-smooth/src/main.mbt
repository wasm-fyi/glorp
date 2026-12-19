fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL

  for kind = 0; kind < 3; kind = kind + 1 {
    let field = sample_field(kind)
    let mesh = extract_surface_nets(field, 2)
    let nv = mesh.vx.length()
    let nq = mesh.quads.length() / 4
    let nt = mesh.tris.length() / 3

    if nv == 0 || nq == 0 || nt != nq * 2 {
      return 0xBAD5F000UL | kind.to_uint64()
    }

    // For closed quad meshes (sphere: kind==0), every vertex-to-vertex quad edge is shared by 2 quads,
    // so Euler characteristic on the quad complex: V - (2*Q) + Q = V - Q == 2!
    if kind == 0 && (nv - nq) != 2 {
      return 0xBAD5F100UL
    }

    let area = mesh_surface_area(mesh)
    hash = fnv1a_u64(hash, nv.to_uint64())
    hash = fnv1a_u64(hash, nq.to_uint64())
    hash = fnv1a_u64(hash, (area * 1024.0).to_int().to_uint64())

    for i = 0; i < nv; i = i + 4 {
      let qx = (mesh.vx[i] * 4096.0).to_int().to_uint64()
      let qy = (mesh.vy[i] * 4096.0).to_int().to_uint64()
      let qz = (mesh.vz[i] * 4096.0).to_int().to_uint64()
      hash = fnv1a_u64(hash, qx ^ (qy << 21) ^ (qz << 42))
    }
  }

  hash
}
