pub struct YenPath {
  cost : Int
  nodes : Array[Int]
  edge_ids : Array[Int]
}

pub struct YenResult {
  paths : Array[YenPath]
  spurs_evaluated : Int
  candidates_pushed : Int
  all_valid : Bool
}

fn path_less(a : YenPath, b : YenPath) -> Bool {
  if a.cost != b.cost {
    return a.cost < b.cost
  }
  let la = a.nodes.length()
  let lb = b.nodes.length()
  let min_len = if la < lb { la } else { lb }
  for i = 0; i < min_len; i = i + 1 {
    if a.nodes[i] != b.nodes[i] {
      return a.nodes[i] < b.nodes[i]
    }
  }
  la < lb
}

fn path_equal(a : YenPath, b : YenPath) -> Bool {
  if a.cost != b.cost || a.nodes.length() != b.nodes.length() {
    return false
  }
  for i = 0; i < a.nodes.length(); i = i + 1 {
    if a.nodes[i] != b.nodes[i] {
      return false
    }
  }
  true
}

priv struct CandMinHeap {
  items : Array[YenPath]
}

fn CandMinHeap::new() -> CandMinHeap {
  { items: [] }
}

fn CandMinHeap::contains(self : CandMinHeap, p : YenPath) -> Bool {
  for i = 0; i < self.items.length(); i = i + 1 {
    if path_equal(self.items[i], p) {
      return true
    }
  }
  false
}

fn CandMinHeap::push(self : CandMinHeap, p : YenPath) -> Bool {
  if self.contains(p) {
    return false
  }
  self.items.push(p)
  let mut i = self.items.length() - 1
  while i > 0 {
    let par = (i - 1) / 2
    if !path_less(self.items[i], self.items[par]) {
      break
    }
    let tmp = self.items[par]
    self.items[par] = self.items[i]
    self.items[i] = tmp
    i = par
  }
  true
}

fn CandMinHeap::pop(self : CandMinHeap) -> YenPath? {
  let n = self.items.length()
  if n == 0 {
    return None
  }
  let top = self.items[0]
  let last = self.items.pop().unwrap()
  if n > 1 {
    self.items[0] = last
    let mut i = 0
    let len = self.items.length()
    while true {
      let l = 2 * i + 1
      let r = l + 1
      let mut best = i
      if l < len && path_less(self.items[l], self.items[best]) {
        best = l
      }
      if r < len && path_less(self.items[r], self.items[best]) {
        best = r
      }
      if best == i {
        break
      }
      let tmp = self.items[i]
      self.items[i] = self.items[best]
      self.items[best] = tmp
      i = best
    }
  }
  Some(top)
}

fn verify_yen_paths(g : CsrGraph, src : Int, dst : Int, paths : Array[YenPath]) -> Bool {
  let seen = FixedArray::make(g.num_v, -1)
  for k = 0; k < paths.length(); k = k + 1 {
    let p = paths[k]
    if p.nodes.length() < 2 || p.nodes[0] != src || p.nodes[p.nodes.length() - 1] != dst {
      return false
    }
    if k > 0 && p.cost < paths[k - 1].cost {
      return false
    }
    let mut cost_sum = 0
    for i = 0; i < p.nodes.length(); i = i + 1 {
      let v = p.nodes[i]
      if seen[v] == k {
        return false
      }
      seen[v] = k
      if i < p.edge_ids.length() {
        let ei = p.edge_ids[i]
        if g.dst[ei] != p.nodes[i + 1] {
          return false
        }
        cost_sum = cost_sum + g.weight[ei]
      }
    }
    if cost_sum != p.cost {
      return false
    }
  }
  true
}

pub fn yen_k_shortest(g : CsrGraph, src : Int, dst : Int, k_limit : Int) -> YenResult {
  let disabled_nodes = FixedArray::make(g.num_v, false)
  let disabled_edges = FixedArray::make(g.num_e, false)

  let first = dijkstra_masked(g, src, dst, disabled_nodes, disabled_edges)
  if !first.found {
    return { paths: [], spurs_evaluated: 0, candidates_pushed: 0, all_valid: true }
  }

  let accepted : Array[YenPath] = [
    { cost: first.cost, nodes: first.nodes, edge_ids: first.edge_ids },
  ]
  let cand_heap = CandMinHeap::new()
  let mut spurs_evaluated = 0
  let mut candidates_pushed = 0

  for k = 1; k < k_limit; k = k + 1 {
    let prev = accepted[k - 1]
    let plen = prev.nodes.length()

    for spur_idx = 0; spur_idx < plen - 1; spur_idx = spur_idx + 1 {
      let spur_node = prev.nodes[spur_idx]

      // Root path prefix [0..spur_idx]
      let mut root_cost = 0
      for r = 0; r < spur_idx; r = r + 1 {
        root_cost = root_cost + g.weight[prev.edge_ids[r]]
        disabled_nodes[prev.nodes[r]] = true
      }

      // Disable outgoing edge used by any accepted path sharing the exact root prefix
      let masked_edge_list : Array[Int] = []
      for j = 0; j < accepted.length(); j = j + 1 {
        let pj = accepted[j]
        if pj.nodes.length() > spur_idx + 1 {
          let mut same_root = true
          for r = 0; r <= spur_idx; r = r + 1 {
            if pj.nodes[r] != prev.nodes[r] {
              same_root = false
              break
            }
          }
          if same_root {
            let ei = pj.edge_ids[spur_idx]
            if !disabled_edges[ei] {
              disabled_edges[ei] = true
              masked_edge_list.push(ei)
            }
          }
        }
      }

      spurs_evaluated = spurs_evaluated + 1
      let spur = dijkstra_masked(g, spur_node, dst, disabled_nodes, disabled_edges)
      if spur.found {
        let total_nodes : Array[Int] = []
        let total_edges : Array[Int] = []
        for r = 0; r < spur_idx; r = r + 1 {
          total_nodes.push(prev.nodes[r])
          total_edges.push(prev.edge_ids[r])
        }
        for s = 0; s < spur.nodes.length(); s = s + 1 {
          total_nodes.push(spur.nodes[s])
        }
        for s = 0; s < spur.edge_ids.length(); s = s + 1 {
          total_edges.push(spur.edge_ids[s])
        }
        let cand : YenPath = {
          cost: root_cost + spur.cost,
          nodes: total_nodes,
          edge_ids: total_edges,
        }
        if cand_heap.push(cand) {
          candidates_pushed = candidates_pushed + 1
        }
      }

      // Restore disabled nodes and edges
      for r = 0; r < spur_idx; r = r + 1 {
        disabled_nodes[prev.nodes[r]] = false
      }
      for m = 0; m < masked_edge_list.length(); m = m + 1 {
        disabled_edges[masked_edge_list[m]] = false
      }
    }

    match cand_heap.pop() {
      None => break
      Some(best_cand) => accepted.push(best_cand)
    }
  }

  let valid = verify_yen_paths(g, src, dst, accepted)
  { paths: accepted, spurs_evaluated, candidates_pushed, all_valid: valid }
}
