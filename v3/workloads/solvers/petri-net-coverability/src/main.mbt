fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn cover_target_two(np : Int, p1 : Int, v1 : Int, p2 : Int, v2 : Int) -> Array[OmegaVal] {
  let arr = Array::make(np, Fin(0))
  arr[p1] = Fin(v1)
  arr[p2] = Fin(v2)
  arr
}

fn cover_target_all_four_wait(np : Int) -> Array[OmegaVal] {
  let arr = Array::make(np, Fin(0))
  arr[4] = Fin(1)
  arr[5] = Fin(1)
  arr[6] = Fin(1)
  arr[7] = Fin(1)
  arr
}

fn analyze_net(
  net : PetriNet,
  max_nodes : Int,
  expect_unbounded_mask : Int,
  h : UInt64,
) -> (KmTree, Array[Array[Int64]], UInt64) {
  let tree = build_coverability_tree(net, max_nodes)
  let invs = compute_p_invariants(net)
  if !verify_tree_invariants(net, tree, invs) {
    panic()
  }
  let umask = tree_unbounded_mask(tree, net.num_places)
  if umask != expect_unbounded_mask {
    panic()
  }
  let dead = tree_dead_transitions(tree)

  let mut acc = fnv1a_u64(h, tree.nodes.length().to_uint64())
  for i = 0; i < tree.nodes.length(); i = i + 1 {
    acc = fnv1a_u64(acc, tree.nodes[i].fired_trans.to_uint64())
  }
  acc = fnv1a_u64(acc, invs.length().to_uint64())
  acc = fnv1a_u64(acc, umask.to_uint64())
  acc = fnv1a_u64(acc, dead.to_uint64())
  for k = 0; k < invs.length(); k = k + 1 {
    for p = 0; p < net.num_places; p = p + 1 {
      acc = fnv1a_u64(acc, invs[k][p].reinterpret_as_uint64())
    }
  }
  (tree, invs, acc)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Bounded Producer-Consumer (bounded, 0 dead transitions, mutual exclusion holds)
  let pc_net = model_bounded_prod_cons()
  let (pc_tree, _, h1) = analyze_net(pc_net, 5000, 0, h)
  if tree_dead_transitions(pc_tree) != 0 { panic() }
  // Mutual exclusion: P_cs (2) and C_cs (5) cannot both have >= 1 token
  if tree_is_coverable(pc_tree, cover_target_two(9, 2, 1, 5, 1)) { panic() }
  h = h1

  // 2. 4-Dining Philosophers (bounded, deadlock state with all 4 holding left fork IS coverable,
  //    adjacent eating (8,9) is NOT coverable, opposite eating (8,10) IS coverable)
  let dp_net = model_dining_philosophers_4()
  let (dp_tree, _, h2) = analyze_net(dp_net, 5000, 0, h)
  if !tree_is_coverable(dp_tree, cover_target_all_four_wait(16)) { panic() }
  if tree_is_coverable(dp_tree, cover_target_two(16, 8, 1, 9, 1)) { panic() }
  if !tree_is_coverable(dp_tree, cover_target_two(16, 8, 1, 10, 1)) { panic() }
  h = h2

  // 3. Readers-Writers (bounded, reader+writer exclusion, 3 concurrent readers coverable, 2 writers NOT coverable)
  let rw_net = model_readers_writers()
  let (rw_tree, _, h3) = analyze_net(rw_net, 5000, 0, h)
  if tree_is_coverable(rw_tree, cover_target_two(5, 1, 1, 3, 1)) { panic() }
  if tree_is_coverable(rw_tree, cover_target_two(5, 3, 2, 0, 0)) { panic() }
  if !tree_is_coverable(rw_tree, cover_target_two(5, 1, 3, 0, 0)) { panic() }
  h = h3

  // 4. Unbounded Manufacturing Pipeline: places 2 (buf_A) and 5 (finished) MUST accelerate to Omega -> mask (1<<2)|(1<<5) = 36
  let pipe_net = model_unbounded_pipeline()
  let (pipe_tree, _, h4) = analyze_net(pipe_net, 5000, (1 << 2) | (1 << 5), h)
  if !tree_is_coverable(pipe_tree, cover_target_two(6, 2, 100, 5, 100)) { panic() }
  h = h4

  // 5. 4-Node Token Ring (bounded, 0 dead transitions, two simultaneous transmitters NOT coverable)
  let tr_net = model_token_ring_4()
  let (tr_tree, _, h5) = analyze_net(tr_net, 5000, 0, h)
  if tree_dead_transitions(tr_tree) != 0 { panic() }
  if tree_is_coverable(tr_tree, cover_target_two(12, 4, 1, 6, 1)) { panic() }
  h = h5

  h
}
