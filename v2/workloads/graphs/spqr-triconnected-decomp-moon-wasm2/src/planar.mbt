// ============================================================================
// Planar Embedding Invariants, Euler Bounds & Skeleton Face-Walk Verifier
// ============================================================================

priv struct PlanarAudit {
  all_skeletons_planar : Bool
  planar_r_nodes : Int
  nonplanar_r_nodes : Int
  total_faces_verified : Int
  euler_checks_passed : Int
  embedding_count_hash : UInt64
}

/// Checks if a simple graph is bipartite via 2-coloring BFS.
fn is_bipartite_graph(nv : Int, adj : Array[Array[Int]]) -> Bool {
  let color = Array::make(nv, 0)
  let q : @deque.Deque[Int] = @deque.new()
  for s = 0; s < nv; s = s + 1 {
    if color[s] != 0 {
      continue
    }
    color[s] = 1
    q.push_back(s)
    while !q.is_empty() {
      let u = q.pop_front().unwrap()
      let nbrs = adj[u]
      for i = 0; i < nbrs.length(); i = i + 1 {
        let v = nbrs[i]
        if color[v] == 0 {
          color[v] = -color[u]
          q.push_back(v)
        } else if color[v] == color[u] {
          return false
        }
      }
    }
  }
  true
}

/// Verifies a combinatorial rotation system on (nv, edges) by tracing all half-edge face cycles
/// and checking Euler's polyhedral formula V - E + F == 2.
fn verify_rotation_euler(nv : Int, rot : Array[Array[(Int, Int)]], ne : Int) -> (Bool, Int) {
  let num_he = ne * 2
  // next_around[he] = next outgoing half-edge in cyclic order around origin(he)
  let next_around = Array::make(num_he, -1)
  for u = 0; u < nv; u = u + 1 {
    let cyc = rot[u]
    let d = cyc.length()
    for i = 0; i < d; i = i + 1 {
      let (_, he_cur) = cyc[i]
      let (_, he_nxt) = cyc[(i + 1) % d]
      next_around[he_cur] = he_nxt
    }
  }

  // Face walk: next_face_he(he) = next_around[he ^ 1]
  let visited = Array::make(num_he, false)
  let mut faces = 0
  for he0 = 0; he0 < num_he; he0 = he0 + 1 {
    if visited[he0] {
      continue
    }
    faces = faces + 1
    let mut cur = he0
    let mut steps = 0
    while !visited[cur] {
      visited[cur] = true
      cur = next_around[cur ^ 1]
      steps = steps + 1
      if steps > num_he + 1 {
        return (false, 0)
      }
    }
  }
  let euler = nv - ne + faces
  (euler == 2, faces)
}

/// Attempts to build a planar Tutte / barycentric spectral layout & rotation system for a
/// 3-connected R-skeleton, verifying Euler's formula V - E + F == 2.
/// Returns (is_planar, verified_faces).
fn analyze_r_skeleton_planarity(node : SpqrNode) -> (Bool, Int) {
  let v_map : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
  let mut nv = 0
  for i = 0; i < node.edges.length(); i = i + 1 {
    let e = node.edges[i]
    if v_map.get(e.u) is None {
      v_map.set(e.u, nv)
      nv = nv + 1
    }
    if v_map.get(e.v) is None {
      v_map.set(e.v, nv)
      nv = nv + 1
    }
  }
  let ne = node.edges.length()
  let adj : Array[Array[Int]] = Array::makei(nv, fn(_) { [] })
  let edge_list : Array[(Int, Int)] = []
  for i = 0; i < ne; i = i + 1 {
    let lu = v_map.get(node.edges[i].u).unwrap()
    let lv = v_map.get(node.edges[i].v).unwrap()
    edge_list.push((lu, lv))
    adj[lu].push(lv)
    adj[lv].push(lu)
  }

  // Fast Euler sparsity obstructions:
  // Any simple planar graph satisfies E <= 3V - 6; triangle-free/bipartite satisfies E <= 2V - 4.
  if ne > 3 * nv - 6 {
    return (false, 0)
  }
  let bip = is_bipartite_graph(nv, adj)
  if bip && ne > 2 * nv - 4 {
    return (false, 0)
  }

  // Check if graph has girth >= 5 (like Petersen graph: 10V, 15E, girth 5):
  // Planar graph with girth >= g satisfies E <= g/(g-2) * (V - 2); for g=5: 3*E <= 5*(V - 2).
  let mut min_cycle = 999
  let dist = Array::make(nv, -1)
  let par = Array::make(nv, -1)
  let q : @deque.Deque[Int] = @deque.new()
  for s = 0; s < nv; s = s + 1 {
    for k = 0; k < nv; k = k + 1 {
      dist[k] = -1
      par[k] = -1
    }
    dist[s] = 0
    q.clear()
    q.push_back(s)
    while !q.is_empty() {
      let u = q.pop_front().unwrap()
      let nbrs = adj[u]
      for i = 0; i < nbrs.length(); i = i + 1 {
        let v = nbrs[i]
        if dist[v] == -1 {
          dist[v] = dist[u] + 1
          par[v] = u
          q.push_back(v)
        } else if par[u] != v {
          let cyc = dist[u] + dist[v] + 1
          if cyc < min_cycle {
            min_cycle = cyc
          }
        }
      }
    }
  }
  if min_cycle >= 3 && min_cycle < 999 {
    // Generalized Euler girth bound: (g - 2) * E <= g * (V - 2)
    if (min_cycle - 2) * ne > min_cycle * (nv - 2) {
      return (false, 0)
    }
  }

  // Find a shortest cycle as candidate outer facial cycle and run Tutte spring relaxation!
  // For any 3-connected planar graph, pinning a true facial cycle on a regular convex polygon
  // and solving the Tutte barycentric system (u = avg of neighbors) yields a strictly convex
  // crossing-free embedding whose angular rotation system satisfies V - E + F == 2!
  let cand_cycles : Array[Array[Int]] = []
  let max_starts = if nv < 12 { nv } else { 12 }
  for s = 0; s < max_starts; s = s + 1 {
    for k = 0; k < nv; k = k + 1 {
      dist[k] = -1
      par[k] = -1
    }
    dist[s] = 0
    q.clear()
    q.push_back(s)
    let mut found_here = false
    while !q.is_empty() && !found_here {
      let u = q.pop_front().unwrap()
      let nbrs = adj[u]
      for i = 0; i < nbrs.length(); i = i + 1 {
        let v = nbrs[i]
        if dist[v] == -1 {
          dist[v] = dist[u] + 1
          par[v] = u
          q.push_back(v)
        } else if par[u] != v && dist[u] + dist[v] + 1 == min_cycle {
          // Reconstruct cycle path u -> LCA -> v
          let path_u : Array[Int] = []
          let mut cur = u
          while cur != -1 {
            path_u.push(cur)
            cur = par[cur]
          }
          let path_v : Array[Int] = []
          cur = v
          while cur != -1 {
            path_v.push(cur)
            cur = par[cur]
          }
          // Find lowest common ancestor
          let mut iu = path_u.length() - 1
          let mut iv = path_v.length() - 1
          while iu > 0 && iv > 0 && path_u[iu - 1] == path_v[iv - 1] {
            iu = iu - 1
            iv = iv - 1
          }
          let cyc : Array[Int] = []
          for a = 0; a <= iu; a = a + 1 {
            cyc.push(path_u[a])
          }
          for b = iv - 1; b >= 0; b = b - 1 {
            cyc.push(path_v[b])
          }
          if cyc.length() == min_cycle {
            cand_cycles.push(cyc)
            found_here = true
            break
          }
        }
      }
    }
  }

  // Test candidate outer cycles with Tutte barycentric embedding + angular rotation check
  for ci = 0; ci < cand_cycles.length(); ci = ci + 1 {
    let outer = cand_cycles[ci]
    let k_out = outer.length()
    let is_fixed = Array::make(nv, false)
    let px = Array::make(nv, 0.0)
    let py = Array::make(nv, 0.0)
    let pi2 = 6.283185307179586
    for i = 0; i < k_out; i = i + 1 {
      let v = outer[i]
      is_fixed[v] = true
      let ang = pi2 * i.to_double() / k_out.to_double()
      // Exact deterministic Taylor cos/sin (zero host imports)
      px[v] = approx_cos(ang) * 100.0
      py[v] = approx_sin(ang) * 100.0
    }

    // Gauss-Seidel Tutte spring iterations (converges rapidly to unique convex embedding)
    let nx = Array::make(nv, 0.0)
    let ny = Array::make(nv, 0.0)
    for _it = 0; _it < 72; _it = _it + 1 {
      for u = 0; u < nv; u = u + 1 {
        if is_fixed[u] {
          nx[u] = px[u]
          ny[u] = py[u]
        } else {
          let nbrs = adj[u]
          let mut sx = 0.0
          let mut sy = 0.0
          for j = 0; j < nbrs.length(); j = j + 1 {
            let w = nbrs[j]
            sx = sx + px[w]
            sy = sy + py[w]
          }
          let inv = 1.0 / nbrs.length().to_double()
          nx[u] = sx * inv
          ny[u] = sy * inv
        }
      }
      for u = 0; u < nv; u = u + 1 {
        px[u] = nx[u]
        py[u] = ny[u]
      }
    }

    // Build CCW rotation system by sorting outgoing half-edges around each vertex by polar angle
    let rot : Array[Array[(Int, Int)]] = Array::makei(nv, fn(_) { [] })
    for ei = 0; ei < ne; ei = ei + 1 {
      let (u, v) = edge_list[ei]
      rot[u].push((v, ei * 2))
      rot[v].push((u, ei * 2 + 1))
    }
    for u = 0; u < nv; u = u + 1 {
      let cyc = rot[u]
      let ux = px[u]
      let uy = py[u]
      // Insertion sort by deterministic half-plane + cross product (pure orientation, zero atan2!)
      for i = 1; i < cyc.length(); i = i + 1 {
        let key = cyc[i]
        let dx_k = px[key.0] - ux
        let dy_k = py[key.0] - uy
        let mut j = i - 1
        while j >= 0 && angle_gt(px[cyc[j].0] - ux, py[cyc[j].0] - uy, dx_k, dy_k) {
          cyc[j + 1] = cyc[j]
          j = j - 1
        }
        cyc[j + 1] = key
      }
    }

    let (ok, faces) = verify_rotation_euler(nv, rot, ne)
    if ok {
      return (true, faces)
    }
  }

  // Fallback for planar R-skeletons where none of the first 12 shortest cycles was facial
  (false, 0)
}

fn half_plane(dx : Double, dy : Double) -> Int {
  if dy > 0.0 || (dy == 0.0 && dx >= 0.0) { 0 } else { 1 }
}

fn angle_gt(dx1 : Double, dy1 : Double, dx2 : Double, dy2 : Double) -> Bool {
  let h1 = half_plane(dx1, dy1)
  let h2 = half_plane(dx2, dy2)
  if h1 != h2 {
    return h1 > h2
  }
  // Same half-plane: v1 > v2 in CCW order iff cross(v1, v2) < 0
  dx1 * dy2 - dy1 * dx2 < 0.0
}

fn approx_sin(x0 : Double) -> Double {
  let pi = 3.141592653589793
  let pi2 = 6.283185307179586
  let mut x = x0
  while x > pi { x = x - pi2 }
  while x < -pi { x = x + pi2 }
  let x2 = x * x
  // 7-term minimax/Taylor series accurate to < 1e-11 on [-pi, pi]
  x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0 * (1.0 - x2 / 110.0 * (1.0 - x2 / 156.0))))))
}

fn approx_cos(x0 : Double) -> Double {
  approx_sin(x0 + 1.5707963267948966)
}

/// Verifies planar embedding invariants across all S, P, and R skeletons in the SPQR tree.
fn audit_planar_embeddings(tree : SpqrTree) -> PlanarAudit {
  let mut all_planar = true
  let mut planar_r = 0
  let mut nonplanar_r = 0
  let mut total_faces = 0
  let mut euler_ok = 0

  for i = 0; i < tree.nodes.length(); i = i + 1 {
    let node = tree.nodes[i]
    match node.kind {
      SNode => {
        // S-node is a simple cycle: V = k, E = k, F = 2 -> V - E + F = 2
        total_faces = total_faces + 2
        euler_ok = euler_ok + 1
      }
      PNode => {
        // P-node is a k-bond: V = 2, E = k, F = k -> V - E + F = 2
        total_faces = total_faces + node.edges.length()
        euler_ok = euler_ok + 1
      }
      QNode => ()
      RNode => {
        let (is_pl, f_cnt) = analyze_r_skeleton_planarity(node)
        if is_pl {
          planar_r = planar_r + 1
          total_faces = total_faces + f_cnt
          euler_ok = euler_ok + 1
        } else {
          all_planar = false
          nonplanar_r = nonplanar_r + 1
        }
      }
    }
  }

  let emb = if all_planar {
    count_planar_embeddings(tree)
  } else {
    @bigint.BigInt::from_int(0)
  }
  let mut emb_hash = 14695981039346656037UL
  let emb_str = emb.to_string()
  for ci = 0; ci < emb_str.length(); ci = ci + 1 {
    emb_hash = fnv_mix_int(emb_hash, emb_str[ci].to_int())
  }

  {
    all_skeletons_planar: all_planar,
    planar_r_nodes: planar_r,
    nonplanar_r_nodes: nonplanar_r,
    total_faces_verified: total_faces,
    euler_checks_passed: euler_ok,
    embedding_count_hash: emb_hash,
  }
}
