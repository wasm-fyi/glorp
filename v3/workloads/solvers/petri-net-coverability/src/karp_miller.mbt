// Karp-Miller Coverability Tree with Omega-acceleration & reachability queries

#derive(Eq, Hash)
priv struct MarkingKey {
  vals : Array[OmegaVal]
}

priv struct KmNode {
  marking : Array[OmegaVal]
  parent : Int
  fired_trans : Int
  depth : Int
}

priv struct KmTree {
  nodes : Array[KmNode]
  fired_counts : Array[Int]
}

fn marking_le(a : Array[OmegaVal], b : Array[OmegaVal]) -> Bool {
  for i = 0; i < a.length(); i = i + 1 {
    if !omega_le(a[i], b[i]) {
      return false
    }
  }
  true
}

fn build_coverability_tree(net : PetriNet, max_nodes : Int) -> KmTree {
  let np = net.num_places
  let nt = net.num_trans
  let m0_omega = Array::makei(np, fn(p) { Fin(net.m0[p]) })

  let nodes : Array[KmNode] = [
    { marking: m0_omega.copy(), parent: -1, fired_trans: -1, depth: 0 },
  ]
  let visited : @hashmap.HashMap[MarkingKey, Int] = @hashmap.HashMap([])
  visited.set({ vals: m0_omega }, 0)

  let queue : @deque.Deque[Int] = @deque.Deque([])
  queue.push_back(0)
  let fired_counts = Array::make(nt, 0)

  while !queue.is_empty() && nodes.length() < max_nodes {
    let uid = queue.pop_front().unwrap()
    let m = nodes[uid].marking

    for t = 0; t < nt; t = t + 1 {
      // Check if transition t is enabled at m
      let mut enabled = true
      for p = 0; p < np; p = p + 1 {
        let req = net.pre[t][p]
        if req > 0 {
          match m[p] {
            Omega => ()
            Fin(v) => if v < req { enabled = false; break }
          }
        }
      }
      if !enabled {
        continue
      }
      fired_counts[t] = fired_counts[t] + 1

      // Fire t -> m_next
      let m_next = Array::makei(np, fn(p) {
        let delta = net.post[t][p] - net.pre[t][p]
        omega_add(m[p], delta)
      })

      // Karp-Miller omega-acceleration against all ancestors of uid (including uid)
      let mut anc = uid
      while anc >= 0 {
        let am = nodes[anc].marking
        if marking_le(am, m_next) {
          for p = 0; p < np; p = p + 1 {
            if omega_lt(am[p], m_next[p]) {
              m_next[p] = Omega
            }
          }
        }
        anc = nodes[anc].parent
      }

      let key : MarkingKey = { vals: m_next }
      if !visited.contains(key) {
        let nid = nodes.length()
        visited.set(key, nid)
        nodes.push({
          marking: m_next,
          parent: uid,
          fired_trans: t,
          depth: nodes[uid].depth + 1,
        })
        queue.push_back(nid)
      }
    }
  }

  { nodes, fired_counts }
}

fn tree_unbounded_mask(tree : KmTree, num_places : Int) -> Int {
  let mut mask = 0
  for i = 0; i < tree.nodes.length(); i = i + 1 {
    let m = tree.nodes[i].marking
    for p = 0; p < num_places; p = p + 1 {
      match m[p] {
        Omega => mask = mask | (1 << p)
        Fin(_) => ()
      }
    }
  }
  mask
}

fn tree_is_coverable(tree : KmTree, target : Array[OmegaVal]) -> Bool {
  for i = 0; i < tree.nodes.length(); i = i + 1 {
    if marking_le(target, tree.nodes[i].marking) {
      return true
    }
  }
  false
}

fn tree_dead_transitions(tree : KmTree) -> Int {
  let mut dead = 0
  for t = 0; t < tree.fired_counts.length(); t = t + 1 {
    if tree.fired_counts[t] == 0 {
      dead = dead + 1
    }
  }
  dead
}

fn verify_tree_invariants(
  net : PetriNet,
  tree : KmTree,
  invs : Array[Array[Int64]],
) -> Bool {
  let np = net.num_places
  for k = 0; k < invs.length(); k = k + 1 {
    let y = invs[k]
    let mut base_sum = 0L
    for p = 0; p < np; p = p + 1 {
      base_sum = base_sum + y[p] * net.m0[p].to_int64()
    }
    for nid = 0; nid < tree.nodes.length(); nid = nid + 1 {
      let m = tree.nodes[nid].marking
      let mut has_omega_in_support = false
      let mut sum = 0L
      for p = 0; p < np; p = p + 1 {
        if y[p] != 0L {
          match m[p] {
            Omega => {
              has_omega_in_support = true
              break
            }
            Fin(v) => sum = sum + y[p] * v.to_int64()
          }
        }
      }
      if has_omega_in_support {
        return false
      }
      if sum != base_sum {
        return false
      }
    }
  }
  true
}
