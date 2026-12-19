// ============================================================================
// Exported Benchmark Entrypoint: DCEL Planar Overlay on WasmGC
// ============================================================================

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL
  let segs = build_subdivision_corpus()

  try {
    let dcel = build_planar_overlay(segs)
    let nv = dcel.vertices.length()
    let ne = dcel.edges.length() / 2
    let nf = dcel.faces.length()
    hash = fnv_mix(hash, nv.to_uint64())
    hash = fnv_mix(hash, ne.to_uint64())
    hash = fnv_mix(hash, nf.to_uint64())

    let mut union_cnt = 0
    let mut inter_cnt = 0
    let mut diff_a_cnt = 0
    let mut diff_b_cnt = 0
    let mut max_depth = 0
    let mut hole_total = 0

    for fid = 0; fid < nf; fid = fid + 1 {
      let f = dcel.faces[fid]
      if !f.is_unbounded {
        if f.inside_a || f.inside_b { union_cnt = union_cnt + 1 }
        if f.inside_a && f.inside_b { inter_cnt = inter_cnt + 1 }
        if f.inside_a && !f.inside_b { diff_a_cnt = diff_a_cnt + 1 }
        if !f.inside_a && f.inside_b { diff_b_cnt = diff_b_cnt + 1 }
        if f.depth > max_depth { max_depth = f.depth }
        hole_total = hole_total + f.inner_holes.length()
      }
      hash = fnv_mix(hash, f.depth.to_uint64())
      hash = fnv_mix(hash, f.inner_holes.length().to_uint64())
      hash = fnv_mix(hash, f.parent_face.to_uint64())
      hash = f.area2.hash(hash)
      let flags = (if f.inside_a { 1UL } else { 0UL }) |
        (if f.inside_b { 2UL } else { 0UL })
      hash = fnv_mix(hash, flags)
    }

    hash = fnv_mix(hash, union_cnt.to_uint64())
    hash = fnv_mix(hash, inter_cnt.to_uint64())
    hash = fnv_mix(hash, diff_a_cnt.to_uint64())
    hash = fnv_mix(hash, diff_b_cnt.to_uint64())
    hash = fnv_mix(hash, max_depth.to_uint64())
    hash = fnv_mix(hash, hole_total.to_uint64())

    // Also verify DcelError exception path on a degenerate zero-length segment
    let degen = Dcel::new()
    let v0 = degen.intern_vertex(Pt::from_ints(5, 5))
    try {
      degen.add_edge_pair(v0, v0, true, false)
    } catch {
      DegenerateSegment(id) => hash = fnv_mix(hash, id.to_uint64() ^ 0xDEADUL)
      BrokenHalfEdgeCycle(e) => hash = fnv_mix(hash, e.to_uint64())
    }
  } catch {
    DegenerateSegment(id) => hash = fnv_mix(hash, id.to_uint64())
    BrokenHalfEdgeCycle(e) => hash = fnv_mix(hash, e.to_uint64())
  }

  hash
}
