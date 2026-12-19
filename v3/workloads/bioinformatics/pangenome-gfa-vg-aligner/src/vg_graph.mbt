// ============================================================================
// WasmGC Bidirected Variation Graph & Oriented Topological DAG Builder
// ============================================================================

enum SiteRole {
  Anchor
  VariantBranch
  InvertedBranch
}

struct OrientedNode {
  node_id : Int      // dense ID in oriented DAG [0..N)
  seg_idx : Int      // underlying GFA segment index
  is_rev : Bool      // true if reverse-complement '-' orientation
  seq : Bytes        // oriented DNA sequence
  preds : Array[Int] // predecessor oriented node IDs
  succs : Array[Int] // successor oriented node IDs
  mut topo_rank : Int
  mut min_coord : Int
  mut max_coord : Int
  mut role : SiteRole
  mut hap_mask : Int // bitmask of GFA P haplotypes visiting this oriented node
}

struct VgGraph {
  nodes : Array[OrientedNode]
  topo_order : Array[Int] // oriented node IDs in Kahn topological order
  handle_to_node : @hashmap.HashMap[Int, Int] // (seg_idx << 1 | is_rev) -> node_id
  num_inverted_nodes : Int
  num_snarl_branches : Int
}

fn handle_key(seg_idx : Int, is_rev : Bool) -> Int {
  (seg_idx << 1) | (if is_rev { 1 } else { 0 })
}

fn ensure_oriented_node(
  doc : GfaDocument,
  nodes : Array[OrientedNode],
  hmap : @hashmap.HashMap[Int, Int],
  seg_idx : Int,
  is_rev : Bool,
) -> Int {
  let key = handle_key(seg_idx, is_rev)
  match hmap.get(key) {
    Some(nid) => nid
    None => {
      let nid = nodes.length()
      let seg = doc.segments[seg_idx]
      let seq = if is_rev { seg.rc_seq } else { seg.seq }
      nodes.push({
        node_id: nid,
        seg_idx,
        is_rev,
        seq,
        preds: Array::new(capacity=4),
        succs: Array::new(capacity=4),
        topo_rank: 0,
        min_coord: seg.tag_so,
        max_coord: seg.tag_so + seq.length(),
        role: if is_rev { InvertedBranch } else { Anchor },
        hap_mask: 0,
      })
      hmap.set(key, nid)
      nid
    }
  }
}

fn array_contains_int(arr : Array[Int], target : Int) -> Bool {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == target {
      return true
    }
  }
  false
}

/// Build the oriented bidirected variation graph from a parsed GFA v1.1 document
/// and compute its exact Kahn topological ordering using @deque.Deque.
fn build_vg_graph(doc : GfaDocument) -> VgGraph {
  let nodes : Array[OrientedNode] = Array::new(capacity=doc.segments.length() + 16)
  let hmap : @hashmap.HashMap[Int, Int] = @hashmap.new(capacity=doc.segments.length() * 2)

  // Materialize all oriented handles referenced by L links
  for i = 0; i < doc.links.length(); i = i + 1 {
    let lnk = doc.links[i]
    let u = ensure_oriented_node(doc, nodes, hmap, lnk.from_seg, lnk.from_rev)
    let v = ensure_oriented_node(doc, nodes, hmap, lnk.to_seg, lnk.to_rev)
    if !array_contains_int(nodes[u].succs, v) {
      nodes[u].succs.push(v)
    }
    if !array_contains_int(nodes[v].preds, u) {
      nodes[v].preds.push(u)
    }
  }

  // Project GFA P haplotype paths onto oriented node bitmasks
  for h = 0; h < doc.paths.length(); h = h + 1 {
    let steps = doc.paths[h].steps
    let hbit = 1 << h
    for s = 0; s < steps.length(); s = s + 1 {
      let st = steps[s]
      let nid = ensure_oriented_node(doc, nodes, hmap, st.seg_idx, st.is_rev)
      nodes[nid].hap_mask = nodes[nid].hap_mask | hbit
    }
  }

  // Kahn's topological sort using @deque.Deque
  let num_nodes = nodes.length()
  let in_deg : Array[Int] = Array::make(num_nodes, 0)
  let queue : @deque.Deque[Int] = @deque.new(capacity=num_nodes)
  for u = 0; u < num_nodes; u = u + 1 {
    in_deg[u] = nodes[u].preds.length()
    if in_deg[u] == 0 {
      queue.push_back(u)
    }
  }

  let topo_order : Array[Int] = Array::new(capacity=num_nodes)
  while !queue.is_empty() {
    match queue.pop_front() {
      Some(u) => {
        nodes[u].topo_rank = topo_order.length()
        topo_order.push(u)
        let succs = nodes[u].succs
        for j = 0; j < succs.length(); j = j + 1 {
          let v = succs[j]
          in_deg[v] = in_deg[v] - 1
          if in_deg[v] == 0 {
            queue.push_back(v)
          }
        }
      }
      None => break
    }
  }

  // Forward coordinate propagation and snarl/branch role classification
  let mut num_inv = 0
  let mut num_branches = 0
  for ti = 0; ti < topo_order.length(); ti = ti + 1 {
    let u = topo_order[ti]
    let node = nodes[u]
    if node.preds.length() > 0 {
      let mut min_c = 1_000_000_000
      let mut max_c = 0
      for pi = 0; pi < node.preds.length(); pi = pi + 1 {
        let p = nodes[node.preds[pi]]
        let p_end_min = p.min_coord + p.seq.length()
        let p_end_max = p.max_coord
        if p_end_min < min_c {
          min_c = p_end_min
        }
        if p_end_max > max_c {
          max_c = p_end_max
        }
      }
      node.min_coord = min_c
      node.max_coord = max_c + node.seq.length()
    } else {
      node.min_coord = 0
      node.max_coord = node.seq.length()
    }

    if node.is_rev {
      node.role = InvertedBranch
      num_inv = num_inv + 1
    } else if node.preds.length() == 1 && nodes[node.preds[0]].succs.length() > 1 {
      node.role = VariantBranch
      num_branches = num_branches + 1
    } else {
      node.role = Anchor
    }
  }

  {
    nodes,
    topo_order,
    handle_to_node: hmap,
    num_inverted_nodes: num_inv,
    num_snarl_branches: num_branches,
  }
}
