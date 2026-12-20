// Exported Benchmark Entrypoint: Multilevel Nested Dissection Graph Ordering & Symbolic Cholesky Verification

fn fnv_mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn run_mesh_ordering(
  g : CsrGraph,
  leaf_limit : Int,
  rng : Ref[UInt64],
  scorer : (Int, Int, Int, Int) -> Int,
  buf : @buffer.Buffer,
  seed_h : UInt64,
) -> UInt64 {
  let n = g.n
  let identity = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    identity[i] = i
  }

  // Baseline: natural ordering symbolic Cholesky fill-in
  let (nat_nnz, nat_flops, _nat_max, _nat_h, _nat_et) = symbolic_cholesky_stats(
    g, identity,
  )

  // Multilevel Nested Dissection ordering with HEM coarsening, FM vertex separators, and MMD leaves
  let tree = build_nested_dissection_tree(g, identity, leaf_limit, rng, scorer)
  let (perm, iperm, sep_total, tree_depth) = flatten_sep_tree(tree, n)
  let (nd_nnz, nd_flops, nd_max_col, nd_etree_h, nd_parent) = symbolic_cholesky_stats(
    g, iperm,
  )

  // Strict fill-in reduction check: Nested Dissection MUST strictly beat natural ordering
  if nd_nnz >= nat_nnz || nd_flops >= nat_flops {
    panic()
  }

  let mut h = seed_h
  h = fnv_mix64(h, n.to_uint64())
  h = fnv_mix64(h, sep_total.to_uint64())
  h = fnv_mix64(h, tree_depth.to_uint64())
  h = fnv_mix64(h, nd_nnz.to_uint64())
  h = fnv_mix64(h, nd_flops.reinterpret_as_uint64())
  h = fnv_mix64(h, nd_max_col.to_uint64())
  h = fnv_mix64(h, nd_etree_h.to_uint64())

  buf.write_int_le(nd_nnz)
  buf.write_int_le(sep_total)
  buf.write_int_le(nd_etree_h)
  for i = 0; i < n; i = i + 1 {
    h = fnv_mix64(h, perm[i].to_uint64())
    h = fnv_mix64(h, (nd_parent[i] + 2).to_uint64())
    if (i & 3) == 0 {
      buf.write_int_le(perm[i])
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x4E44_4F52_4445_2026UL }
  let buf = Buffer(capacity=4096)
  let mut h = 14695981039346656037UL
  let scorer = fm_balance_scorer

  // Mesh 1: 2D 9-point FEM grid (24x24) with two interior holes (~544 vertices)
  let m1 = gen_perforated_fem_2d(24, 24)
  h = run_mesh_ordering(m1, 24, rng, scorer, buf, h)

  // Mesh 2: 2D triangulated cylindrical annulus (16 rings x 32 sectors = 512 vertices)
  let m2 = gen_annulus_tri_2d(16, 32)
  h = run_mesh_ordering(m2, 24, rng, scorer, buf, h)

  // Mesh 3: 3D finite-difference stencil cube (9x9x9 = 729 vertices)
  let m3 = gen_stencil_3d(9, 9, 9)
  h = run_mesh_ordering(m3, 24, rng, scorer, buf, h)

  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = fnv_mix64(h, bytes[i].to_uint64())
  }
  h
}
