// ============================================================================
// WasmGC Cactus Graph + Eulerian Bridge-Tree Solver
// ============================================================================

struct CactusEdge {
  seg_id : Int
  u_net : Int
  v_net : Int
  is_bridge : Bool
}

struct BridgeTreeNode {
  id : Int
  nets : Array[Int]
  cycle_edges : Array[Int] // non-bridge black edges inside this 2-ECC
  children : Array[(Int, BridgeTreeNode)] // (bridge_seg_id, child_node)
  euler_walks : Array[Array[Int]] // Eulerian / cycle walks in this 2-ECC
}

struct CactusGraph {
  num_nets : Int
  side_to_net : Array[Int]
  net_sides : Array[Array[Int]]
  edges : Array[CactusEdge] // indexed by seg_id
  net_adj : Array[Array[(Int, Int)]] // (neighbor_net, seg_id)
  is_bridge : Array[Bool]
  net_to_ecc : Array[Int]
  bridge_tree_roots : Array[BridgeTreeNode]
  total_bridges : Int
  total_eccs : Int
}

fn uf_find(parent : Array[Int], x : Int) -> Int {
  let mut r = x
  while parent[r] != r {
    r = parent[r]
  }
  let mut c = x
  while c != r {
    let nxt = parent[c]
    parent[c] = r
    c = nxt
  }
  r
}

fn uf_union(parent : Array[Int], a : Int, b : Int) -> Unit {
  let ra = uf_find(parent, a)
  let rb = uf_find(parent, b)
  if ra != rb {
    if ra < rb {
      parent[rb] = ra
    } else {
      parent[ra] = rb
    }
  }
}

/// Build the Cactus multigraph by contracting gray-edge connected components
/// into net nodes, then run Tarjan bridge-finding & 2-ECC bridge-tree
/// decomposition + Eulerian cycle extraction.
fn build_cactus_graph(graph : GfaGraph) -> CactusGraph {
  let num_segs = graph.segments.length()
  let num_sides = num_segs * 2
  let uf : Array[Int] = Array::make(num_sides, 0)
  for i = 0; i < num_sides; i = i + 1 {
    uf[i] = i
  }

  for s = 0; s < num_sides; s = s + 1 {
    let adj = graph.side_adj[s]
    for k = 0; k < adj.length(); k = k + 1 {
      uf_union(uf, s, adj[k])
    }
  }

  // Assign contiguous net IDs 0..num_nets-1
  let root_to_net : Array[Int] = Array::make(num_sides, -1)
  let side_to_net : Array[Int] = Array::make(num_sides, 0)
  let net_sides : Array[Array[Int]] = Array::new(capacity=num_sides)
  let mut num_nets = 0
  for s = 0; s < num_sides; s = s + 1 {
    let r = uf_find(uf, s)
    if root_to_net[r] < 0 {
      root_to_net[r] = num_nets
      net_sides.push(Array::new(capacity=4))
      num_nets = num_nets + 1
    }
    let nid = root_to_net[r]
    side_to_net[s] = nid
    net_sides[nid].push(s)
  }

  let edges : Array[CactusEdge] = Array::new(capacity=num_segs)
  let net_adj : Array[Array[(Int, Int)]] = Array::new(capacity=num_nets)
  for i = 0; i < num_nets; i = i + 1 {
    net_adj.push(Array::new(capacity=4))
  }

  for seg = 0; seg < num_segs; seg = seg + 1 {
    let u = side_to_net[2 * seg]
    let v = side_to_net[2 * seg + 1]
    edges.push({ seg_id: seg, u_net: u, v_net: v, is_bridge: false })
    net_adj[u].push((v, seg))
    if u != v {
      net_adj[v].push((u, seg))
    }
  }

  // Tarjan's bridge-finding algorithm on multigraph (tracking parent edge ID)
  let tin : Array[Int] = Array::make(num_nets, -1)
  let low : Array[Int] = Array::make(num_nets, 0)
  let is_bridge : Array[Bool] = Array::make(num_segs, false)
  let timer : Ref[Int] = { val: 0 }

  fn tarjan_dfs(u : Int, parent_edge : Int) -> Unit {
    tin[u] = timer.val
    low[u] = timer.val
    timer.val = timer.val + 1
    let adj = net_adj[u]
    for i = 0; i < adj.length(); i = i + 1 {
      let (v, eid) = adj[i]
      if eid == parent_edge {
        continue
      }
      if tin[v] >= 0 {
        if tin[v] < low[u] {
          low[u] = tin[v]
        }
      } else {
        tarjan_dfs(v, eid)
        if low[v] < low[u] {
          low[u] = low[v]
        }
        if low[v] > tin[u] {
          is_bridge[eid] = true
        }
      }
    }
  }

  for u = 0; u < num_nets; u = u + 1 {
    if tin[u] < 0 {
      tarjan_dfs(u, -1)
    }
  }

  let mut total_bridges = 0
  for s = 0; s < num_segs; s = s + 1 {
    if is_bridge[s] {
      total_bridges = total_bridges + 1
      let e = edges[s]
      edges[s] = { seg_id: e.seg_id, u_net: e.u_net, v_net: e.v_net, is_bridge: true }
    }
  }

  // Assign 2-ECC IDs by BFS ignoring bridge edges
  let net_to_ecc : Array[Int] = Array::make(num_nets, -1)
  let ecc_nets : Array[Array[Int]] = Array::new(capacity=num_nets)
  let q : @deque.Deque[Int] = @deque.new()
  let mut total_eccs = 0
  for u = 0; u < num_nets; u = u + 1 {
    if net_to_ecc[u] >= 0 {
      continue
    }
    let cid = total_eccs
    total_eccs = total_eccs + 1
    let members : Array[Int] = Array::new(capacity=4)
    net_to_ecc[u] = cid
    q.push_back(u)
    while not(q.is_empty()) {
      match q.pop_front() {
        Some(cur) => {
          members.push(cur)
          let adj = net_adj[cur]
          for i = 0; i < adj.length(); i = i + 1 {
            let (nxt, eid) = adj[i]
            if not(is_bridge[eid]) && net_to_ecc[nxt] < 0 {
              net_to_ecc[nxt] = cid
              q.push_back(nxt)
            }
          }
        }
        None => ()
      }
    }
    ecc_nets.push(members)
  }

  // Group non-bridge black edges and bridge connections per 2-ECC
  let ecc_edges : Array[Array[Int]] = Array::new(capacity=total_eccs)
  let ecc_adj : Array[Array[(Int, Int)]] = Array::new(capacity=total_eccs)
  for c = 0; c < total_eccs; c = c + 1 {
    ecc_edges.push(Array::new(capacity=4))
    ecc_adj.push(Array::new(capacity=4))
  }
  for s = 0; s < num_segs; s = s + 1 {
    let e = edges[s]
    let cu = net_to_ecc[e.u_net]
    let cv = net_to_ecc[e.v_net]
    if is_bridge[s] {
      ecc_adj[cu].push((cv, s))
      ecc_adj[cv].push((cu, s))
    } else {
      ecc_edges[cu].push(s)
    }
  }

  // Extract Eulerian / cycle walks for each 2-ECC with >= 1 non-bridge edge
  fn extract_ecc_walks(nets : Array[Int], c_edges : Array[Int]) -> Array[Array[Int]] {
    let walks : Array[Array[Int]] = Array::new(capacity=2)
    if c_edges.length() == 0 {
      return walks
    }
    // Hierholzer-style edge traversal over the 2-ECC subgraph
    let used : Array[Bool] = Array::make(num_segs, false)
    let local_adj : Array[Array[(Int, Int)]] = Array::new(capacity=nets.length())
    let net_local_idx : Array[Int] = Array::make(num_nets, -1)
    for i = 0; i < nets.length(); i = i + 1 {
      net_local_idx[nets[i]] = i
      local_adj.push(Array::new(capacity=4))
    }
    for i = 0; i < c_edges.length(); i = i + 1 {
      let sid = c_edges[i]
      let e = edges[sid]
      let lu = net_local_idx[e.u_net]
      let lv = net_local_idx[e.v_net]
      local_adj[lu].push((e.v_net, sid))
      if lu != lv {
        local_adj[lv].push((e.u_net, sid))
      }
    }

    for start_i = 0; start_i < nets.length(); start_i = start_i + 1 {
      let start_net = nets[start_i]
      let lidx = net_local_idx[start_net]
      let mut has_unused = false
      for k = 0; k < local_adj[lidx].length(); k = k + 1 {
        let (_, sid) = local_adj[lidx][k]
        if not(used[sid]) {
          has_unused = true
          break
        }
      }
      if not(has_unused) {
        continue
      }
      let stack : Array[Int] = Array::new(capacity=16)
      let circuit : Array[Int] = Array::new(capacity=16)
      stack.push(start_net)
      while stack.length() > 0 {
        let cur = stack[stack.length() - 1]
        let cl = net_local_idx[cur]
        let adj = local_adj[cl]
        let mut pushed = false
        for k = 0; k < adj.length(); k = k + 1 {
          let (nxt, sid) = adj[k]
          if not(used[sid]) {
            used[sid] = true
            stack.push(nxt)
            pushed = true
            break
          }
        }
        if not(pushed) {
          let popped = stack.pop()
          match popped {
            Some(v) => circuit.push(v)
            None => ()
          }
        }
      }
      walks.push(circuit)
    }
    walks
  }

  // Rooted Bridge-Tree construction via DFS over 2-ECCs
  let ecc_vis : Array[Bool] = Array::make(total_eccs, false)
  fn build_bt_node(cid : Int) -> BridgeTreeNode {
    ecc_vis[cid] = true
    let children : Array[(Int, BridgeTreeNode)] = Array::new(capacity=2)
    let adj = ecc_adj[cid]
    for i = 0; i < adj.length(); i = i + 1 {
      let (nxt, bridge_sid) = adj[i]
      if not(ecc_vis[nxt]) {
        children.push((bridge_sid, build_bt_node(nxt)))
      }
    }
    let walks = extract_ecc_walks(ecc_nets[cid], ecc_edges[cid])
    {
      id: cid,
      nets: ecc_nets[cid],
      cycle_edges: ecc_edges[cid],
      children,
      euler_walks: walks,
    }
  }

  let bridge_tree_roots : Array[BridgeTreeNode] = Array::new(capacity=2)
  for c = 0; c < total_eccs; c = c + 1 {
    if not(ecc_vis[c]) {
      bridge_tree_roots.push(build_bt_node(c))
    }
  }

  {
    num_nets,
    side_to_net,
    net_sides,
    edges,
    net_adj,
    is_bridge,
    net_to_ecc,
    bridge_tree_roots,
    total_bridges,
    total_eccs,
  }
}
