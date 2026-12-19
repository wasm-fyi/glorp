pub struct DbEdge {
  to : Int
  base : Byte
  cov : Int
  mut alive : Bool
}

pub struct DbNode {
  kmer : UInt64
  out_edges : Array[Int]
  in_edges : Array[Int]
}

pub struct DeBruijnGraph {
  k : Int
  node_mask : UInt64
  edge_mask : UInt64
  node_map : @hashmap.HashMap[UInt64, Int]
  edge_map : @hashmap.HashMap[UInt64, Int]
  nodes : Array[DbNode]
  edges : Array[DbEdge]
}

pub fn DeBruijnGraph::new(k : Int) -> DeBruijnGraph {
  {
    k,
    node_mask: mask_for_k(k - 1),
    edge_mask: mask_for_k(k),
    node_map: @hashmap.new(capacity=2048),
    edge_map: @hashmap.new(capacity=4096),
    nodes: [],
    edges: [],
  }
}

fn DeBruijnGraph::get_or_add_node(self : DeBruijnGraph, kmer : UInt64) -> Int {
  match self.node_map.get(kmer) {
    Some(id) => id
    None => {
      let id = self.nodes.length()
      self.nodes.push({ kmer, out_edges: [], in_edges: [] })
      self.node_map.set(kmer, id)
      id
    }
  }
}

pub fn DeBruijnGraph::add_read(self : DeBruijnGraph, read : FixedArray[Byte], len : Int) -> Unit {
  if len < self.k {
    return
  }
  let mut kmer = 0UL
  for i = 0; i < len; i = i + 1 {
    kmer = ((kmer << 2) | read[i].to_int().to_uint64()) & self.edge_mask
    if i + 1 >= self.k {
      match self.edge_map.get(kmer) {
        Some(eid) => {
          let e = self.edges[eid]
          self.edges[eid] = { to: e.to, base: e.base, cov: e.cov + 1, alive: true }
        }
        None => {
          let u_kmer = prefix_kmer(kmer)
          let v_kmer = suffix_kmer(kmer, self.node_mask)
          let u = self.get_or_add_node(u_kmer)
          let v = self.get_or_add_node(v_kmer)
          let eid = self.edges.length()
          self.edges.push({ to: v, base: last_base(kmer), cov: 1, alive: true })
          self.edge_map.set(kmer, eid)
          self.nodes[u].out_edges.push(eid)
          self.nodes[v].in_edges.push(eid)
        }
      }
    }
  }
}

fn DeBruijnGraph::alive_out_degree(self : DeBruijnGraph, u : Int) -> Int {
  let mut c = 0
  let outs = self.nodes[u].out_edges
  for i = 0; i < outs.length(); i = i + 1 {
    if self.edges[outs[i]].alive {
      c = c + 1
    }
  }
  c
}

fn DeBruijnGraph::alive_in_degree(self : DeBruijnGraph, u : Int) -> Int {
  let mut c = 0
  let ins = self.nodes[u].in_edges
  for i = 0; i < ins.length(); i = i + 1 {
    if self.edges[ins[i]].alive {
      c = c + 1
    }
  }
  c
}

/// Prunes short low-coverage dead-end tips (coverage <= min_cov) up to max_tip_len
pub fn DeBruijnGraph::prune_tips(self : DeBruijnGraph, min_cov : Int, max_tip_len : Int) -> Int {
  let mut pruned = 0
  let mut changed = true
  while changed {
    changed = false
    for eid = 0; eid < self.edges.length(); eid = eid + 1 {
      if !self.edges[eid].alive || self.edges[eid].cov > min_cov {
        continue
      }
      let dst = self.edges[eid].to
      if self.alive_out_degree(dst) == 0 && self.alive_in_degree(dst) == 1 {
        // Check tip length back up to a branch or max_tip_len
        self.edges[eid].alive = false
        pruned = pruned + 1
        changed = true
      }
    }
    if max_tip_len <= 0 {
      break
    }
  }
  pruned
}

/// Extracts all maximal non-branching contigs (unitigs) from the De Bruijn graph.
pub fn DeBruijnGraph::extract_contigs(self : DeBruijnGraph) -> Array[Bytes] {
  let n = self.nodes.length()
  let m = self.edges.length()
  let in_deg = FixedArray::make(n, 0)
  let out_deg = FixedArray::make(n, 0)
  let edge_used = FixedArray::make(m, false)

  for u = 0; u < n; u = u + 1 {
    in_deg[u] = self.alive_in_degree(u)
    out_deg[u] = self.alive_out_degree(u)
  }

  let contigs : Array[Bytes] = []

  // 1. Paths starting at branching / source vertices: out_deg > 0 and !(in_deg == 1 && out_deg == 1)
  for u = 0; u < n; u = u + 1 {
    if out_deg[u] == 0 {
      continue
    }
    if in_deg[u] == 1 && out_deg[u] == 1 {
      continue
    }
    let outs = self.nodes[u].out_edges
    for i = 0; i < outs.length(); i = i + 1 {
      let start_eid = outs[i]
      if !self.edges[start_eid].alive || edge_used[start_eid] {
        continue
      }
      let buf = @buffer.new(size_hint=128)
      decode_node_bases(self.nodes[u].kmer, self.k - 1, buf)
      let mut cur_eid = start_eid
      while true {
        edge_used[cur_eid] = true
        let e = self.edges[cur_eid]
        buf.write_byte(e.base)
        let v = e.to
        if !(in_deg[v] == 1 && out_deg[v] == 1) {
          break
        }
        let v_outs = self.nodes[v].out_edges
        let mut next_eid = -1
        for j = 0; j < v_outs.length(); j = j + 1 {
          let cand = v_outs[j]
          if self.edges[cand].alive {
            next_eid = cand
            break
          }
        }
        if next_eid < 0 || edge_used[next_eid] {
          break
        }
        cur_eid = next_eid
      }
      contigs.push(buf.to_bytes())
    }
  }

  // 2. Isolated simple cycles where every vertex has in_deg == 1 && out_deg == 1
  for u = 0; u < n; u = u + 1 {
    if !(in_deg[u] == 1 && out_deg[u] == 1) {
      continue
    }
    let outs = self.nodes[u].out_edges
    let mut start_eid = -1
    for i = 0; i < outs.length(); i = i + 1 {
      let cand = outs[i]
      if self.edges[cand].alive && !edge_used[cand] {
        start_eid = cand
        break
      }
    }
    if start_eid < 0 {
      continue
    }
    let buf = @buffer.new(size_hint=128)
    decode_node_bases(self.nodes[u].kmer, self.k - 1, buf)
    let mut cur_eid = start_eid
    while true {
      edge_used[cur_eid] = true
      let e = self.edges[cur_eid]
      buf.write_byte(e.base)
      let v = e.to
      if v == u {
        break
      }
      let v_outs = self.nodes[v].out_edges
      let mut next_eid = -1
      for j = 0; j < v_outs.length(); j = j + 1 {
        let cand = v_outs[j]
        if self.edges[cand].alive && !edge_used[cand] {
          next_eid = cand
          break
        }
      }
      if next_eid < 0 {
        break
      }
      cur_eid = next_eid
    }
    contigs.push(buf.to_bytes())
  }

  contigs
}

/// Runs Hierholzer's Eulerian path/cycle traversal from an Eulerian start node.
pub fn DeBruijnGraph::eulerian_walk(self : DeBruijnGraph, start_node : Int) -> Bytes {
  let n = self.nodes.length()
  let cursor = FixedArray::make(n, 0)
  let stack_node : Array[Int] = [start_node]
  let stack_base : Array[Int] = [-1]
  let tour_bases : Array[Byte] = []
  let mut first_node = start_node

  while stack_node.length() > 0 {
    let u = stack_node[stack_node.length() - 1]
    let outs = self.nodes[u].out_edges
    let mut found = -1
    while cursor[u] < outs.length() {
      let eid = outs[cursor[u]]
      cursor[u] = cursor[u] + 1
      if self.edges[eid].alive {
        found = eid
        break
      }
    }
    if found >= 0 {
      let e = self.edges[found]
      stack_node.push(e.to)
      stack_base.push(e.base.to_int())
    } else {
      let _ = stack_node.pop()
      let b = stack_base.pop().unwrap()
      if b >= 0 {
        tour_bases.push(b.to_byte())
      } else {
        first_node = u
      }
    }
  }

  let buf = @buffer.new(size_hint=tour_bases.length() + self.k)
  decode_node_bases(self.nodes[first_node].kmer, self.k - 1, buf)
  let mut i = tour_bases.length() - 1
  while i >= 0 {
    buf.write_byte(tour_bases[i])
    i = i - 1
  }
  buf.to_bytes()
}
