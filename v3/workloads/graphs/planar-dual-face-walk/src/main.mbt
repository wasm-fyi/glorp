pub fn benchmark() -> UInt64 {
  let specs : Array[PlanarSpec] = [
    make_octahedron(),
    make_cube(),
    make_triangulated_grid(8, 8),
    make_triangulated_grid(14, 14),
    make_concentric_web(6, 12),
    make_concentric_web(10, 12),
    make_apollonian(4),
    make_apollonian(5),
  ]

  let mut digest = 14695981039346656037UL
  let mut euler_pass = 0
  for i = 0; i < specs.length(); i = i + 1 {
    let sp = specs[i]
    let dcel = DCEL::build(sp.xs, sp.ys, sp.edges)
    if dcel.euler_ok {
      euler_pass += 1
    } else {
      digest = fnv_step(digest, 0xbadface0UL + i.to_uint64())
    }
    digest = fnv_step(digest, dcel.verts.length().to_uint64())
    digest = fnv_step(digest, dcel.faces.length().to_uint64())
    digest = fnv_step(digest, dcel.outer_face.to_uint64())
    let mut area_sum = 0L
    for fi = 0; fi < dcel.faces.length(); fi = fi + 1 {
      let f = dcel.faces[fi]
      area_sum += f.area2
      digest = fnv_step(digest, f.deg.to_uint64())
    }
    // Sum of all face signed areas (including negative outer face) must equal 0!
    digest = fnv_step(digest, area_sum.reinterpret_as_uint64())

    let dual = DualGraph::from_dcel(dcel)
    let dual_h = dual.analyze(dcel.outer_face)
    digest = fnv_step(digest, dual_h)
  }

  digest = fnv_step(digest, euler_pass.to_uint64())
  mix64(digest)
}
