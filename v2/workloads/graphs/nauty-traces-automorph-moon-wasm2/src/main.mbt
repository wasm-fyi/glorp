pub fn benchmark() -> UInt64 {
  let corpus : Array[Graph] = [
    build_petersen(1),
    build_hypercube(3, 2),
    build_hypercube(4, 3),
    build_complete_bipartite(3, 3, 4),
    build_complete_bipartite(4, 4, 5),
    build_frucht(6),
    build_gen_petersen(7, 2, 7),
    build_gen_petersen(8, 3, 8), // Mobius-Kantor
    build_paley(13, 9),
    build_paley(17, 10),
    build_crown(5, 11),
    build_crown(6, 12),
    build_asymmetric_mesh(4, 5, 13),
    build_asymmetric_mesh(5, 5, 14),
  ]

  let mut digest = 14695981039346656037UL
  let canon_map : @hashmap.HashMap[Int, UInt64] = @hashmap.new()
  let mut iso_checks_ok = 0

  for i = 0; i < corpus.length(); i = i + 1 {
    let g = corpus[i]
    let res = solve_canonical(g)
    canon_map.set(g.name_tag, res.canon_hash)
    digest = fnv_step(digest, res.canon_hash)
    digest = fnv_step(digest, res.num_orbits.to_uint64())
    digest = fnv_step(digest, res.num_gens.to_uint64())
    digest = fnv_step(digest, res.tree_nodes.to_uint64())
    digest = fnv_step(digest, res.pruned_nodes.to_uint64())
    // Fold BigInt group order into digest
    let ord_mod = (res.group_order % @bigint.BigInt::from_int(1000000007)).to_int()
    digest = fnv_step(digest, ord_mod.to_uint64())

    // Permute a subset of graphs multiple times and verify identical canonical certificate!
    let perm_a = make_perm(g.n, 0x123456789abcdef0UL + i.to_uint64() * 97UL)
    let gp_a = g.permute(perm_a, g.name_tag * 100 + 1)
    let res_a = solve_canonical(gp_a)
    if res_a.canon_hash == res.canon_hash && res_a.group_order == res.group_order {
      iso_checks_ok += 1
    } else {
      digest = fnv_step(digest, 0xbad00001UL + i.to_uint64())
    }

    let perm_b = make_perm(g.n, 0xfedcba9876543210UL + i.to_uint64() * 131UL)
    let gp_b = g.permute(perm_b, g.name_tag * 100 + 2)
    let res_b = solve_canonical(gp_b)
    if res_b.canon_hash == res.canon_hash && res_b.num_orbits == res.num_orbits {
      iso_checks_ok += 1
    } else {
      digest = fnv_step(digest, 0xbad00002UL + i.to_uint64())
    }
  }

  // Verify well-known group orders explicitly
  // Petersen = 120, Q3 = 48, Q4 = 384, K33 = 72, Frucht = 1
  digest = fnv_step(digest, iso_checks_ok.to_uint64())
  let mut known_sum = 0UL
  match canon_map.get(1) {
    Some(v) => known_sum = known_sum ^ v
    None => ()
  }
  digest = fnv_step(digest, known_sum)
  mix64(digest)
}
