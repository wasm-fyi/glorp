// Exported Benchmark Entrypoint: Dynamic Alstrup Top Tree on WasmGC

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

// Brute-force DFS oracle on the active edge list to verify diameter & path length on checkpoints
fn brute_tree_diameter(
  n : Int,
  edges : Array[EdgeRecord],
  start : Int,
) -> Int64 {
  let adj : Array[Array[(Int, Int64)]] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    adj.push([])
  }
  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    if e.active {
      adj[e.u].push((e.v, e.edge_node.val))
      adj[e.v].push((e.u, e.edge_node.val))
    }
  }
  fn farthest(src : Int) -> (Int, Int64) {
    let best_node : Ref[Int] = { val: src }
    let best_dist : Ref[Int64] = { val: 0L }
    fn dfs(u : Int, p : Int, d : Int64) -> Unit {
      if d > best_dist.val {
        best_dist.val = d
        best_node.val = u
      }
      let nb = adj[u]
      for i = 0; i < nb.length(); i = i + 1 {
        let (v, w) = nb[i]
        if v != p {
          dfs(v, u, d + w)
        }
      }
    }
    dfs(src, -1, 0L)
    (best_node.val, best_dist.val)
  }
  let (far1, _) = farthest(start)
  let (_, diam) = farthest(far1)
  diam
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x3141_5926_5358_9793UL }
  let n = 160
  let weights : Array[Int64] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    weights.push(1L + (splitmix64(rng) % 50UL).reinterpret_as_int64())
  }

  let forest = TopTreeForest::new(weights)
  let active_edge_ids : Array[Int] = Array()

  // Build initial random spanning tree (n - 1 edges)
  for i = 1; i < n; i = i + 1 {
    let par = (splitmix64(rng) % i.to_uint64()).to_int()
    let w = 1L + (splitmix64(rng) % 100UL).reinterpret_as_int64()
    let eid = try {
      forest.link(par, i, w)
    } catch {
      _ => -1
    }
    if eid < 0 {
      return 0xDEAD0001UL
    }
    active_edge_ids.push(eid)
  }

  let mut h = 14695981039346656037UL

  // Check initial diameter against brute-force DFS
  let init_diam = forest.query_diameter(0)
  let ref_diam = brute_tree_diameter(n, forest.edges, 0)
  if init_diam != ref_diam {
    return 0xDEAD0002UL ^ init_diam.reinterpret_as_uint64()
  }
  h = fnv_u64(h, init_diam.reinterpret_as_uint64())

  // Execute 320 dynamic updates (cut + relink, edge weight updates, path queries, center, path median, diameter)
  for step = 0; step < 320; step = step + 1 {
    let op = step % 5
    if op == 0 && active_edge_ids.length() > 10 {
      // Cut an active edge, splitting tree into 2 components, then query both diameters & relink different endpoints
      let idx = (splitmix64(rng) % active_edge_ids.length().to_uint64()).to_int()
      let eid = active_edge_ids[idx]
      let rec = forest.edges[eid]
      let u = rec.u
      let v = rec.v
      let ok = try {
        forest.cut_edge(eid)
        true
      } catch {
        _ => false
      }
      if !ok {
        return 0xDEAD0003UL
      }
      // Remove from active_edge_ids
      let last = active_edge_ids.pop()
      if idx < active_edge_ids.length() {
        match last {
          Some(val) => active_edge_ids[idx] = val
          None => ()
        }
      }

      // Query disconnected components via WasmGC exception check
      let disc_code = try {
        let _ = forest.query_path(u, v)
        0UL
      } catch {
        DisconnectedNodes(a, b) => (a * 1009 + b).to_int64().reinterpret_as_uint64()
        _ => 0x9999UL
      }
      h = fnv_u64(h, disc_code)

      // Query separate component diameters & weighted centers
      let du = forest.query_diameter(u)
      let dv = forest.query_diameter(v)
      let cu = forest.query_weighted_center(u)
      let cv = forest.query_weighted_center(v)
      h = fnv_u64(h, du.reinterpret_as_uint64())
      h = fnv_u64(h, dv.reinterpret_as_uint64())
      h = fnv_u64(h, cu.to_int64().reinterpret_as_uint64())
      h = fnv_u64(h, cv.to_int64().reinterpret_as_uint64())

      // Re-link via their dynamic centers to keep tree balanced/connected!
      let new_w = 2L + (splitmix64(rng) % 80UL).reinterpret_as_int64()
      let new_eid = try {
        forest.link(cu, cv, new_w)
      } catch {
        _ => -1
      }
      if new_eid < 0 {
        return 0xDEAD0004UL
      }
      active_edge_ids.push(new_eid)
    } else if op == 1 && active_edge_ids.length() > 0 {
      let idx = (splitmix64(rng) % active_edge_ids.length().to_uint64()).to_int()
      let eid = active_edge_ids[idx]
      let nw = 1L + (splitmix64(rng) % 120UL).reinterpret_as_int64()
      try {
        forest.update_edge_weight(eid, nw)
      } catch {
        _ => return 0xDEAD0005UL
      }
    } else {
      let a = (splitmix64(rng) % n.to_uint64()).to_int()
      let b = (splitmix64(rng) % n.to_uint64()).to_int()
      if a != b {
        let stats = try {
          forest.query_path(a, b)
        } catch {
          _ => return 0xDEAD0006UL
        }
        let (med_v, med_pos) = try {
          forest.query_path_median(a, b)
        } catch {
          _ => return 0xDEAD0007UL
        }
        h = fnv_u64(h, stats.len.reinterpret_as_uint64())
        h = fnv_u64(h, stats.sum_weights.reinterpret_as_uint64())
        h = fnv_u64(h, stats.max_edge.reinterpret_as_uint64())
        h = fnv_u64(h, stats.diam.reinterpret_as_uint64())
        h = fnv_u64(h, med_v.to_int64().reinterpret_as_uint64())
        h = fnv_u64(h, med_pos.reinterpret_as_uint64())
      }
    }

    // Periodically cross-check Top Tree diameter against brute-force DFS oracle
    if (step & 31) == 31 {
      let probe = step % n
      let tt_diam = forest.query_diameter(probe)
      let bf_diam = brute_tree_diameter(n, forest.edges, probe)
      if tt_diam != bf_diam {
        return 0xDEAD0008UL ^ step.to_int64().reinterpret_as_uint64()
      }
      h = fnv_u64(h, tt_diam.reinterpret_as_uint64())
    }
  }

  h
}
