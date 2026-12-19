// ============================================================================
// SPQR Tree Construction, S/P/Q/R Skeleton Merging & Mathematical Auditor
// ============================================================================

priv enum SpqrKind {
  SNode
  PNode
  QNode
  RNode
}

priv struct SkeletonEdge {
  u : Int       // original vertex ID (0..n-1)
  v : Int       // original vertex ID (0..n-1)
  is_virtual : Bool
  real_id : Int // >= 0 for real edges, -1 for virtual edges
  virt_tag : Int
  mut tree_nbr : Int // neighboring SPQR node ID across this virtual edge (-1 if real)
}

priv struct SpqrNode {
  id : Int
  kind : SpqrKind
  edges : Array[SkeletonEdge]
  neighbors : Array[Int]
}

priv struct SpqrTree {
  n_orig : Int
  nodes : Array[SpqrNode]
  s_count : Int
  p_count : Int
  q_count : Int
  r_count : Int
  tree_edges : Int
}

fn kind_code(k : SpqrKind) -> Int {
  match k {
    SNode => 1
    PNode => 2
    QNode => 3
    RNode => 4
  }
}

/// Merges adjacent Polygons -> maximal S-nodes and adjacent Bonds -> maximal P-nodes,
/// builds explicit Q-node attachments and R-node skeletons, and links tree edges.
fn build_spqr_tree(g : MultiGraph, ctx : PalmContext, raw_comps : Array[SplitComponent]) -> SpqrTree {
  let num_raw = raw_comps.length()
  let comp_alive = Array::make(num_raw, true)
  let comp_kind : Array[RawCompKind] = Array::makei(num_raw, fn(i) { raw_comps[i].kind })
  let comp_edges : Array[Array[Int]] = Array::makei(num_raw, fn(i) {
    let src = raw_comps[i].edges
    let dst : Array[Int] = []
    for j = 0; j < src.length(); j = j + 1 {
      dst.push(src[j])
    }
    dst
  })

  // Map every WorkEdge ID -> owning raw component ID
  let owner = Array::make(ctx.work_edges.length(), -1)
  for ci = 0; ci < num_raw; ci = ci + 1 {
    let es = comp_edges[ci]
    for j = 0; j < es.length(); j = j + 1 {
      owner[es[j]] = ci
    }
  }

  // Merge adjacent Bonds into maximal P-nodes and adjacent Polygons into maximal S-nodes
  let mut changed = true
  while changed {
    changed = false
    for ci = 0; ci < num_raw; ci = ci + 1 {
      if !comp_alive[ci] {
        continue
      }
      let ki = comp_kind[ci]
      match ki {
        Triconnected => continue
        _ => ()
      }
      let es = comp_edges[ci]
      let mut merged_here = false
      for j = 0; j < es.length(); j = j + 1 {
        let wid = es[j]
        let twin = ctx.work_edges[wid].twin
        if twin < 0 {
          continue
        }
        let cj = owner[twin]
        if cj < 0 || cj == ci || !comp_alive[cj] {
          continue
        }
        let same_kind = match (ki, comp_kind[cj]) {
          (Bond, Bond) => true
          (Polygon, Polygon) => true
          _ => false
        }
        if same_kind {
          // Merge cj into ci by cancelling the shared virtual pair (wid, twin)
          let merged : Array[Int] = []
          for a = 0; a < es.length(); a = a + 1 {
            if es[a] != wid {
              merged.push(es[a])
            }
          }
          let es_j = comp_edges[cj]
          for b = 0; b < es_j.length(); b = b + 1 {
            let ej = es_j[b]
            if ej != twin {
              merged.push(ej)
              owner[ej] = ci
            }
          }
          owner[wid] = -1
          owner[twin] = -1
          comp_edges[ci] = merged
          comp_edges[cj] = []
          comp_alive[cj] = false
          changed = true
          merged_here = true
          break
        }
      }
      if merged_here {
        break
      }
    }
  }

  // Assign final SPQR node IDs for surviving S, P, R skeletons
  let raw_to_node = Array::make(num_raw, -1)
  let nodes : Array[SpqrNode] = []
  let mut s_cnt = 0
  let mut p_cnt = 0
  let mut q_cnt = 0
  let mut r_cnt = 0

  for ci = 0; ci < num_raw; ci = ci + 1 {
    if !comp_alive[ci] {
      continue
    }
    let nid = nodes.length()
    raw_to_node[ci] = nid
    let sk_kind = match comp_kind[ci] {
      Polygon => {
        s_cnt = s_cnt + 1
        SNode
      }
      Bond => {
        p_cnt = p_cnt + 1
        PNode
      }
      Triconnected => {
        r_cnt = r_cnt + 1
        RNode
      }
    }
    nodes.push({ id: nid, kind: sk_kind, edges: [], neighbors: [] })
  }

  // Populate skeleton edges (converting vertex IDs back to original 0..n-1) and link S/P/R neighbors
  let mut spr_tree_edges = 0
  for ci = 0; ci < num_raw; ci = ci + 1 {
    let nid = raw_to_node[ci]
    if nid < 0 {
      continue
    }
    let es = comp_edges[ci]
    for j = 0; j < es.length(); j = j + 1 {
      let wid = es[j]
      let we = ctx.work_edges[wid]
      let u_orig = ctx.num_to_orig[we.u]
      let v_orig = ctx.num_to_orig[we.v]
      match we.kind {
        Real(rid) => {
          nodes[nid].edges.push({
            u: u_orig,
            v: v_orig,
            is_virtual: false,
            real_id: rid,
            virt_tag: -1,
            tree_nbr: -1,
          })
        }
        Virtual(vtag) => {
          let twin_owner = owner[we.twin]
          let nbr_nid = if twin_owner >= 0 { raw_to_node[twin_owner] } else { -1 }
          nodes[nid].edges.push({
            u: u_orig,
            v: v_orig,
            is_virtual: true,
            real_id: -1,
            virt_tag: vtag,
            tree_nbr: nbr_nid,
          })
          if nbr_nid >= 0 {
            nodes[nid].neighbors.push(nbr_nid)
            if nid < nbr_nid {
              spr_tree_edges = spr_tree_edges + 1
            }
          }
        }
      }
    }
  }

  // Attach explicit Q-nodes for each real edge (standard Di Battista & Tamassia SPQR model)
  let spr_count = nodes.length()
  for nid = 0; nid < spr_count; nid = nid + 1 {
    let es = nodes[nid].edges
    for j = 0; j < es.length(); j = j + 1 {
      let se = es[j]
      if !se.is_virtual {
        let qid = nodes.length()
        q_cnt = q_cnt + 1
        let q_edges : Array[SkeletonEdge] = [
          {
            u: se.u,
            v: se.v,
            is_virtual: false,
            real_id: se.real_id,
            virt_tag: -1,
            tree_nbr: -1,
          },
          {
            u: se.u,
            v: se.v,
            is_virtual: true,
            real_id: -1,
            virt_tag: -2 - se.real_id,
            tree_nbr: nid,
          },
        ]
        nodes.push({ id: qid, kind: QNode, edges: q_edges, neighbors: [nid] })
        nodes[nid].neighbors.push(qid)
        se.tree_nbr = qid
        spr_tree_edges = spr_tree_edges + 1
      }
    }
  }

  {
    n_orig: g.n,
    nodes,
    s_count: s_cnt,
    p_count: p_cnt,
    q_count: q_cnt,
    r_count: r_cnt,
    tree_edges: spr_tree_edges,
  }
}

/// Checks 3-vertex-connectivity of an R-skeleton directly by verifying:
/// 1. Simple graph (no self-loops, no parallel edges)
/// 2. |V| >= 4 and every vertex has degree >= 3
/// 3. Removing ANY pair {x, y} of vertices leaves the remaining |V| - 2 vertices connected!
fn verify_triconnected_skeleton(node : SpqrNode) -> Bool {
  let v_map : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
  let mut nv = 0
  for i = 0; i < node.edges.length(); i = i + 1 {
    let e = node.edges[i]
    if e.u == e.v {
      return false
    }
    if v_map.get(e.u) is None {
      v_map.set(e.u, nv)
      nv = nv + 1
    }
    if v_map.get(e.v) is None {
      v_map.set(e.v, nv)
      nv = nv + 1
    }
  }
  if nv < 4 {
    return false
  }

  let adj : Array[Array[Int]] = Array::makei(nv, fn(_) { [] })
  let seen_pairs : @hashmap.HashMap[UInt64, Bool] = @hashmap.from_array([])
  for i = 0; i < node.edges.length(); i = i + 1 {
    let e = node.edges[i]
    let lu = v_map.get(e.u).unwrap()
    let lv = v_map.get(e.v).unwrap()
    let pk = pair_key(lu, lv)
    if seen_pairs.get(pk) is Some(_) {
      return false // parallel edge illegal in R-node
    }
    seen_pairs.set(pk, true)
    adj[lu].push(lv)
    adj[lv].push(lu)
  }

  for u = 0; u < nv; u = u + 1 {
    if adj[u].length() < 3 {
      return false
    }
  }

  // Exact vertex-cut check: removing any pair (x, y) must leave remaining nv - 2 vertices connected
  let vis = Array::make(nv, 0)
  let mut epoch = 0
  let q : @deque.Deque[Int] = @deque.new()

  for x = 0; x < nv; x = x + 1 {
    for y = x + 1; y < nv; y = y + 1 {
      epoch = epoch + 1
      let start = if x != 0 && y != 0 {
        0
      } else if x != 1 && y != 1 {
        1
      } else {
        2
      }
      vis[start] = epoch
      q.clear()
      q.push_back(start)
      let mut reached = 1
      while !q.is_empty() {
        let cur = q.pop_front().unwrap()
        let nbrs = adj[cur]
        for k = 0; k < nbrs.length(); k = k + 1 {
          let nxt = nbrs[k]
          if nxt == x || nxt == y || vis[nxt] == epoch {
            continue
          }
          vis[nxt] = epoch
          reached = reached + 1
          q.push_back(nxt)
        }
      }
      if reached != nv - 2 {
        return false
      }
    }
  }
  true
}

/// Strictly verifies all 5 mathematical SPQR theorems on the decomposed tree.
fn audit_spqr_tree(g : MultiGraph, tree : SpqrTree) -> Unit raise SpqrInvariantError {
  let num_nodes = tree.nodes.length()
  if num_nodes == 0 {
    raise InvalidSpqrTree(g.name)
  }

  // 1. Verify tree topology: connected, |E_tree| == |V_tree| - 1, no adjacent S-S or P-P nodes
  if tree.tree_edges != num_nodes - 1 {
    raise InvalidSpqrTree(g.name)
  }
  let vis = Array::make(num_nodes, false)
  let q : @deque.Deque[Int] = @deque.new()
  vis[0] = true
  q.push_back(0)
  let mut seen_nodes = 1
  while !q.is_empty() {
    let u = q.pop_front().unwrap()
    let nu = tree.nodes[u]
    for i = 0; i < nu.neighbors.length(); i = i + 1 {
      let v = nu.neighbors[i]
      let nv = tree.nodes[v]
      match (nu.kind, nv.kind) {
        (SNode, SNode) | (PNode, PNode) => raise InvalidSpqrTree(g.name)
        _ => ()
      }
      if !vis[v] {
        vis[v] = true
        seen_nodes = seen_nodes + 1
        q.push_back(v)
      }
    }
  }
  if seen_nodes != num_nodes {
    raise InvalidSpqrTree(g.name)
  }

  // 2. Verify exact real-edge reconstruction + virtual-edge twin pairing
  let real_seen = Array::make(g.edges.length(), 0)
  let virt_counts : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
  let virt_pairs : @hashmap.HashMap[Int, UInt64] = @hashmap.from_array([])

  for nid = 0; nid < num_nodes; nid = nid + 1 {
    let node = tree.nodes[nid]
    match node.kind {
      QNode => {
        if node.edges.length() != 2 || node.neighbors.length() != 1 {
          raise InvalidSkeleton(g.name)
        }
        continue
      }
      _ => ()
    }

    for j = 0; j < node.edges.length(); j = j + 1 {
      let e = node.edges[j]
      if !e.is_virtual {
        if e.real_id < 0 || e.real_id >= g.edges.length() {
          raise ReconstructionMismatch(g.name)
        }
        let orig = g.edges[e.real_id]
        if pair_key(e.u, e.v) != pair_key(orig.u, orig.v) {
          raise ReconstructionMismatch(g.name)
        }
        real_seen[e.real_id] = real_seen[e.real_id] + 1
      } else {
        let pk = pair_key(e.u, e.v)
        match virt_pairs.get(e.virt_tag) {
          Some(prev_pk) => {
            if prev_pk != pk {
              raise ReconstructionMismatch(g.name)
            }
          }
          None => virt_pairs.set(e.virt_tag, pk)
        }
        virt_counts.set(e.virt_tag, virt_counts.get(e.virt_tag).unwrap_or(0) + 1)
      }
    }

    // 3. Verify skeleton structural class (S = cycle >= 3, P = bond >= 3, R = 3-connected simple)
    match node.kind {
      SNode => {
        if node.edges.length() < 3 {
          raise InvalidSkeleton(g.name)
        }
        let deg : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
        let adj : @hashmap.HashMap[Int, Array[Int]] = @hashmap.from_array([])
        for j = 0; j < node.edges.length(); j = j + 1 {
          let e = node.edges[j]
          deg.set(e.u, deg.get(e.u).unwrap_or(0) + 1)
          deg.set(e.v, deg.get(e.v).unwrap_or(0) + 1)
          match adj.get(e.u) {
            Some(a) => a.push(e.v)
            None => adj.set(e.u, [e.v])
          }
          match adj.get(e.v) {
            Some(a) => a.push(e.u)
            None => adj.set(e.v, [e.u])
          }
        }
        if deg.size() != node.edges.length() {
          raise InvalidSkeleton(g.name)
        }
        let mut ok_deg = true
        deg.each(fn(_, d) {
          if d != 2 {
            ok_deg = false
          }
        })
        if !ok_deg {
          raise InvalidSkeleton(g.name)
        }
        // Verify single cycle (connected)
        let start_v = node.edges[0].u
        let seen_v : @hashmap.HashMap[Int, Bool] = @hashmap.from_array([])
        let bq : @deque.Deque[Int] = @deque.new()
        seen_v.set(start_v, true)
        bq.push_back(start_v)
        while !bq.is_empty() {
          let cur = bq.pop_front().unwrap()
          let nbrs = adj.get(cur).unwrap()
          for k = 0; k < nbrs.length(); k = k + 1 {
            if seen_v.get(nbrs[k]) is None {
              seen_v.set(nbrs[k], true)
              bq.push_back(nbrs[k])
            }
          }
        }
        if seen_v.size() != deg.size() {
          raise InvalidSkeleton(g.name)
        }
      }
      PNode => {
        if node.edges.length() < 3 {
          raise InvalidSkeleton(g.name)
        }
        let pk0 = pair_key(node.edges[0].u, node.edges[0].v)
        for j = 1; j < node.edges.length(); j = j + 1 {
          if pair_key(node.edges[j].u, node.edges[j].v) != pk0 {
            raise InvalidSkeleton(g.name)
          }
        }
      }
      RNode => {
        if !verify_triconnected_skeleton(node) {
          raise NotTriconnected(g.name)
        }
      }
      QNode => ()
    }
  }

  // Every real edge must appear in EXACTLY ONE S/P/R skeleton
  for i = 0; i < real_seen.length(); i = i + 1 {
    if real_seen[i] != 1 {
      raise ReconstructionMismatch(g.name)
    }
  }
  // Every virtual edge tag must appear in EXACTLY TWO skeletons
  let mut virt_ok = true
  virt_counts.each(fn(_, c) {
    if c != 2 {
      virt_ok = false
    }
  })
  if !virt_ok {
    raise ReconstructionMismatch(g.name)
  }
}

/// Computes exact count of distinct combinatorial planar embeddings from the SPQR tree
/// using arbitrary-precision BigInt: prod_{P} (deg(P) - 1)! * prod_{R} 2.
fn count_planar_embeddings(tree : SpqrTree) -> @bigint.BigInt {
  let mut total = @bigint.BigInt::from_int(1)
  for i = 0; i < tree.nodes.length(); i = i + 1 {
    let node = tree.nodes[i]
    match node.kind {
      PNode => {
        let k = node.edges.length()
        for f = 2; f < k; f = f + 1 {
          total = total * @bigint.BigInt::from_int(f)
        }
      }
      RNode => {
        total = total * @bigint.BigInt::from_int(2)
      }
      _ => ()
    }
  }
  total
}
