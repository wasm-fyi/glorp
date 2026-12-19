fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_f64_q(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 10000.0).round().to_int64()
  fnv_mix(h, q.reinterpret_as_uint64())
}

fn hash_we_mesh(h_in : UInt64, m : WEMesh, vol : Double) -> UInt64 {
  let mut h = fnv_mix(h_in, m.verts.length().to_uint64())
  h = fnv_mix(h, m.edges.length().to_uint64())
  h = fnv_mix(h, m.faces.length().to_uint64())
  h = fnv_mix(h, m.welded_dups.to_uint64())
  h = fnv_mix(h, m.removed_degen.to_uint64())
  h = fnv_mix(h, m.split_tjunctions.to_uint64())
  h = fnv_mix(h, m.flipped_faces.to_uint64())
  h = fnv_mix(h, m.filled_holes.to_uint64())
  h = fnv_mix(h, m.filled_tris.to_uint64())
  h = hash_f64_q(h, vol)
  for i = 0; i < m.edges.length(); i = i + 1 {
    let e = m.edges[i]
    h = fnv_mix(h, e.v_start.id.to_uint64())
    h = fnv_mix(h, e.v_end.id.to_uint64())
    match e.f_left {
      Some(fl) => h = fnv_mix(h, fl.id.to_uint64())
      None => ()
    }
    match e.f_right {
      Some(fr) => h = fnv_mix(h, fr.id.to_uint64())
      None => ()
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let soup1 = build_corrupted_cad_soup(4, 3, 4, false, 0x57696e6765643031UL)
  let m1 = repair_triangle_soup(soup1)
  let (ok1, vol1) = m1.verify_closed_manifold()
  if !ok1 || m1.split_tjunctions == 0 || m1.filled_holes == 0 ||
    m1.flipped_faces == 0 {
    return 0UL
  }

  let soup2 = build_corrupted_cad_soup(5, 4, 4, true, 0x57696e6765643032UL)
  let m2 = repair_triangle_soup(soup2)
  let (ok2, vol2) = m2.verify_closed_manifold()
  if !ok2 || m2.split_tjunctions == 0 || m2.filled_holes == 0 ||
    m2.flipped_faces == 0 {
    return 0UL
  }

  let mut h = 14695981039346656037UL
  h = hash_we_mesh(h, m1, vol1)
  h = hash_we_mesh(h, m2, vol2)
  h
}
