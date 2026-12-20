// ============================================================================
// Hopcroft-Tarjan Palm Tree Builder:
//   Phase 0: Split-Multiple-Edges into Bond components -> Simple Biconnected G'
//   Phase 1: DFS1 (tree arcs, fronds, lowpt1, strict lowpt2, subtree size nd)
//   Phase 2: O(V+E) bucket sort by phi(e) into acceptable adjacency lists
//   Phase 3: DFS2 contiguous subtree renumbering (1..n), start_path, highpt
// ============================================================================

priv enum WorkEdgeKind {
  Real(Int)       // original real edge ID
  Virtual(Int)    // virtual edge ID
}

priv struct WorkEdge {
  mut u : Int     // oriented source (in 1..n after DFS2, 0..n-1 before)
  mut v : Int     // oriented target (in 1..n after DFS2, 0..n-1 before)
  kind : WorkEdgeKind
  mut is_tree : Bool
  mut start_path : Bool
  mut removed : Bool
  twin : Int      // twin WorkEdge ID for virtual edges (-1 for real edges)
}

priv enum RawCompKind {
  Bond
  Polygon
  Triconnected
}

priv struct SplitComponent {
  kind : RawCompKind
  edges : Array[Int] // WorkEdge IDs belonging to this split component
}

priv struct PalmContext {
  n : Int
  work_edges : Array[WorkEdge]
  pre_bonds : Array[SplitComponent]
  // Indexed 1..n (index 0 unused)
  num_to_orig : Array[Int]
  orig_to_num : Array[Int]
  parent : Array[Int]
  parent_edge : Array[Int]
  nd : Array[Int]
  lowpt1 : Array[Int]
  lowpt2 : Array[Int]
  deg : Array[Int]
  adj_palm : Array[Array[Int]]       // ordered outgoing WorkEdge IDs per vertex 1..n
  tree_children : Array[Array[Int]]  // ordered tree children per vertex 1..n
  highpt_list : Array[Array[Int]]    // incoming fronds (WorkEdge IDs) per vertex 1..n in descending source order
  mut next_virt_tag : Int
  mut active_edge_count : Int
}

fn PalmContext::alloc_real_edge(self : PalmContext, u : Int, v : Int, real_id : Int) -> Int {
  let id = self.work_edges.length()
  self.work_edges.push({
    u,
    v,
    kind: Real(real_id),
    is_tree: false,
    start_path: false,
    removed: false,
    twin: -1,
  })
  id
}

/// Allocates a pair of twin virtual edges (ve_split, ve_rem) between endpoints (u, v).
fn PalmContext::alloc_virtual_pair(self : PalmContext, u : Int, v : Int) -> (Int, Int) {
  let vtag = self.next_virt_tag
  self.next_virt_tag = vtag + 1
  let id_split = self.work_edges.length()
  let id_rem = id_split + 1
  self.work_edges.push({
    u,
    v,
    kind: Virtual(vtag),
    is_tree: false,
    start_path: false,
    removed: true, // placed directly into a finished split component
    twin: id_rem,
  })
  self.work_edges.push({
    u,
    v,
    kind: Virtual(vtag),
    is_tree: false,
    start_path: false,
    removed: false, // remains active in the working graph
    twin: id_split,
  })
  (id_split, id_rem)
}

fn build_palm_tree(g : MultiGraph) -> PalmContext {
  let n = g.n
  let ctx : PalmContext = {
    n,
    work_edges: [],
    pre_bonds: [],
    num_to_orig: Array::make(n + 1, 0),
    orig_to_num: Array::make(n, 0),
    parent: Array::make(n + 1, 0),
    parent_edge: Array::make(n + 1, -1),
    nd: Array::make(n + 1, 0),
    lowpt1: Array::make(n + 1, 0),
    lowpt2: Array::make(n + 1, 0),
    deg: Array::make(n + 1, 0),
    adj_palm: Array::makei(n + 1, fn(_) { [] }),
    tree_children: Array::makei(n + 1, fn(_) { [] }),
    highpt_list: Array::makei(n + 1, fn(_) { [] }),
    next_virt_tag: 0,
    active_edge_count: 0,
  }

  // Phase 0: Extract parallel edges into Bond components so working graph G' is strictly simple
  let bundles : @hashmap.HashMap[UInt64, Array[RawEdge]] = @hashmap.from_array([])
  let bundle_keys : Array[UInt64] = []
  for i = 0; i < g.edges.length(); i = i + 1 {
    let e = g.edges[i]
    let k = pair_key(e.u, e.v)
    match bundles.get(k) {
      Some(arr) => arr.push(e)
      None => {
        bundles.set(k, [e])
        bundle_keys.push(k)
      }
    }
  }

  let simple_edges : Array[Int] = []
  let adj0 : Array[Array[(Int, Int)]] = Array::makei(n, fn(_) { [] })

  for bi = 0; bi < bundle_keys.length(); bi = bi + 1 {
    let k = bundle_keys[bi]
    let grp = bundles.get(k).unwrap()
    let u0 = grp[0].u
    let v0 = grp[0].v
    if grp.length() == 1 {
      let wid = ctx.alloc_real_edge(u0, v0, grp[0].id)
      simple_edges.push(wid)
      adj0[u0].push((v0, wid))
      adj0[v0].push((u0, wid))
    } else {
      let comp_edges : Array[Int] = []
      for j = 0; j < grp.length(); j = j + 1 {
        let wid = ctx.alloc_real_edge(u0, v0, grp[j].id)
        ctx.work_edges[wid].removed = true
        comp_edges.push(wid)
      }
      let (ve_split, ve_rem) = ctx.alloc_virtual_pair(u0, v0)
      comp_edges.push(ve_split)
      ctx.pre_bonds.push({ kind: Bond, edges: comp_edges })
      simple_edges.push(ve_rem)
      adj0[u0].push((v0, ve_rem))
      adj0[v0].push((u0, ve_rem))
    }
  }
  ctx.active_edge_count = simple_edges.length()

  // Phase 1: DFS1 on simple biconnected graph G' from root 0
  let dfs1_num = Array::make(n, 0)
  let dfs1_nd = Array::make(n, 0)
  let dfs1_low1 = Array::make(n, 0)
  let dfs1_low2 = Array::make(n, 0)
  let edge_oriented = Array::make(ctx.work_edges.length(), false)
  let oriented_list : Array[Int] = []
  let mut counter1 = 0

  fn dfs1(u : Int, parent_u : Int) -> Unit {
    counter1 = counter1 + 1
    dfs1_num[u] = counter1
    dfs1_low1[u] = counter1
    dfs1_low2[u] = counter1
    dfs1_nd[u] = 1

    let nbrs = adj0[u]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let (w, wid) = nbrs[i]
      if edge_oriented[wid] {
        continue
      }
      if dfs1_num[w] == 0 {
        // Tree arc u -> w
        edge_oriented[wid] = true
        let we = ctx.work_edges[wid]
        we.u = u
        we.v = w
        we.is_tree = true
        oriented_list.push(wid)

        dfs1(w, u)
        dfs1_nd[u] = dfs1_nd[u] + dfs1_nd[w]

        // Strict lowpt1 / lowpt2 update (lowpt2 strictly > lowpt1 when distinct)
        if dfs1_low1[w] < dfs1_low1[u] {
          let cand2 = if dfs1_low1[u] < dfs1_low2[w] { dfs1_low1[u] } else { dfs1_low2[w] }
          dfs1_low2[u] = cand2
          dfs1_low1[u] = dfs1_low1[w]
        } else if dfs1_low1[w] == dfs1_low1[u] {
          if dfs1_low2[w] < dfs1_low2[u] {
            dfs1_low2[u] = dfs1_low2[w]
          }
        } else if dfs1_low1[w] < dfs1_low2[u] {
          dfs1_low2[u] = dfs1_low1[w]
        }
      } else if dfs1_num[w] < dfs1_num[u] && w != parent_u {
        // Back-edge frond u -> w
        edge_oriented[wid] = true
        let we = ctx.work_edges[wid]
        we.u = u
        we.v = w
        we.is_tree = false
        oriented_list.push(wid)

        if dfs1_num[w] < dfs1_low1[u] {
          dfs1_low2[u] = dfs1_low1[u]
          dfs1_low1[u] = dfs1_num[w]
        } else if dfs1_num[w] > dfs1_low1[u] && dfs1_num[w] < dfs1_low2[u] {
          dfs1_low2[u] = dfs1_num[w]
        }
      }
    }
  }

  dfs1(0, -1)

  // Phase 2: O(V + E) Bucket sort of outgoing edges by phi(e)
  let num_buckets = 3 * n + 3
  let buckets : Array[Array[Int]] = Array::makei(num_buckets, fn(_) { [] })
  for i = 0; i < oriented_list.length(); i = i + 1 {
    let wid = oriented_list[i]
    let we = ctx.work_edges[wid]
    let phi = if !we.is_tree {
      3 * dfs1_num[we.v] + 1
    } else if dfs1_low2[we.v] < dfs1_num[we.u] {
      3 * dfs1_low1[we.v]
    } else {
      3 * dfs1_low1[we.v] + 2
    }
    buckets[phi].push(wid)
  }

  let sorted_adj0 : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  for b = 0; b < num_buckets; b = b + 1 {
    let bucket = buckets[b]
    for j = 0; j < bucket.length(); j = j + 1 {
      let wid = bucket[j]
      let we = ctx.work_edges[wid]
      sorted_adj0[we.u].push(wid)
    }
  }

  // Phase 3: DFS2 contiguous subtree renumbering (1..n) + start_path + lowpt in new numbering
  let mut m_num = n
  let mut start_flag = true

  fn dfs2(u_orig : Int, par_new : Int, par_wid : Int) -> Unit {
    let u_new = m_num - dfs1_nd[u_orig] + 1
    ctx.orig_to_num[u_orig] = u_new
    ctx.num_to_orig[u_new] = u_orig
    ctx.nd[u_new] = dfs1_nd[u_orig]
    ctx.parent[u_new] = par_new
    ctx.parent_edge[u_new] = par_wid
    ctx.lowpt1[u_new] = u_new
    ctx.lowpt2[u_new] = u_new

    let out = sorted_adj0[u_orig]
    for i = 0; i < out.length(); i = i + 1 {
      let wid = out[i]
      let we = ctx.work_edges[wid]
      if we.is_tree {
        we.start_path = start_flag
        start_flag = false
        let w_orig = we.v
        dfs2(w_orig, u_new, wid)
        let w_new = ctx.orig_to_num[w_orig]
        ctx.tree_children[u_new].push(w_new)

        if ctx.lowpt1[w_new] < ctx.lowpt1[u_new] {
          let cand2 = if ctx.lowpt1[u_new] < ctx.lowpt2[w_new] {
            ctx.lowpt1[u_new]
          } else {
            ctx.lowpt2[w_new]
          }
          ctx.lowpt2[u_new] = cand2
          ctx.lowpt1[u_new] = ctx.lowpt1[w_new]
        } else if ctx.lowpt1[w_new] == ctx.lowpt1[u_new] {
          if ctx.lowpt2[w_new] < ctx.lowpt2[u_new] {
            ctx.lowpt2[u_new] = ctx.lowpt2[w_new]
          }
        } else if ctx.lowpt1[w_new] < ctx.lowpt2[u_new] {
          ctx.lowpt2[u_new] = ctx.lowpt1[w_new]
        }
      } else {
        we.start_path = start_flag
        start_flag = true
        let w_new = ctx.orig_to_num[we.v]
        if w_new < ctx.lowpt1[u_new] {
          ctx.lowpt2[u_new] = ctx.lowpt1[u_new]
          ctx.lowpt1[u_new] = w_new
        } else if w_new > ctx.lowpt1[u_new] && w_new < ctx.lowpt2[u_new] {
          ctx.lowpt2[u_new] = w_new
        }
      }
    }
    m_num = m_num - 1
  }

  dfs2(0, 0, -1)

  // Remap all oriented active edges and pre-bond edges into 1..n vertex numbering
  for i = 0; i < ctx.work_edges.length(); i = i + 1 {
    let we = ctx.work_edges[i]
    we.u = ctx.orig_to_num[we.u]
    we.v = ctx.orig_to_num[we.v]
  }

  for u_orig = 0; u_orig < n; u_orig = u_orig + 1 {
    let u_new = ctx.orig_to_num[u_orig]
    let out = sorted_adj0[u_orig]
    for i = 0; i < out.length(); i = i + 1 {
      let wid = out[i]
      let we = ctx.work_edges[wid]
      ctx.adj_palm[u_new].push(wid)
      ctx.deg[we.u] = ctx.deg[we.u] + 1
      ctx.deg[we.v] = ctx.deg[we.v] + 1
    }
  }

  // Build highpt_list[v] in strictly descending order of frond source u (from n down to 1)
  for u = n; u >= 1; u = u - 1 {
    let out = ctx.adj_palm[u]
    for i = 0; i < out.length(); i = i + 1 {
      let wid = out[i]
      let we = ctx.work_edges[wid]
      if !we.is_tree {
        ctx.highpt_list[we.v].push(wid)
      }
    }
  }

  ctx
}
