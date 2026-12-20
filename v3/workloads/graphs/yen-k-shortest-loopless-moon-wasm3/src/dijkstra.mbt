pub struct DijkResult {
  found : Bool
  cost : Int
  nodes : Array[Int]
  edge_ids : Array[Int]
}

priv struct HeapItem {
  dist : Int
  node : Int
}

priv struct NodeMinHeap {
  items : Array[HeapItem]
}

fn NodeMinHeap::new() -> NodeMinHeap {
  { items: [] }
}

fn NodeMinHeap::push(self : NodeMinHeap, dist : Int, node : Int) -> Unit {
  self.items.push({ dist, node })
  let mut i = self.items.length() - 1
  while i > 0 {
    let p = (i - 1) / 2
    if self.items[p].dist <= self.items[i].dist {
      break
    }
    let tmp = self.items[p]
    self.items[p] = self.items[i]
    self.items[i] = tmp
    i = p
  }
}

fn NodeMinHeap::pop(self : NodeMinHeap) -> HeapItem? {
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
      if l < len && self.items[l].dist < self.items[best].dist {
        best = l
      }
      if r < len && self.items[r].dist < self.items[best].dist {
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

pub fn dijkstra_masked(
  g : CsrGraph,
  src : Int,
  dst : Int,
  disabled_nodes : FixedArray[Bool],
  disabled_edges : FixedArray[Bool],
) -> DijkResult {
  let inf = 1000000000
  let n = g.num_v
  let dist = FixedArray::make(n, inf)
  let parent = FixedArray::make(n, -1)
  let parent_edge = FixedArray::make(n, -1)

  if disabled_nodes[src] || disabled_nodes[dst] {
    return { found: false, cost: inf, nodes: [], edge_ids: [] }
  }

  dist[src] = 0
  let pq = NodeMinHeap::new()
  pq.push(0, src)

  while true {
    match pq.pop() {
      None => break
      Some(top) => {
        let u = top.node
        let d = top.dist
        if d > dist[u] {
          continue
        }
        if u == dst {
          break
        }
        let e_lo = g.offsets[u]
        let e_hi = g.offsets[u + 1]
        for ei = e_lo; ei < e_hi; ei = ei + 1 {
          if disabled_edges[ei] {
            continue
          }
          let v = g.dst[ei]
          if disabled_nodes[v] {
            continue
          }
          let nd = d + g.weight[ei]
          if nd < dist[v] {
            dist[v] = nd
            parent[v] = u
            parent_edge[v] = ei
            pq.push(nd, v)
          }
        }
      }
    }
  }

  if dist[dst] >= inf {
    return { found: false, cost: inf, nodes: [], edge_ids: [] }
  }

  let rev_nodes : Array[Int] = []
  let rev_edges : Array[Int] = []
  let mut cur = dst
  while cur != -1 {
    rev_nodes.push(cur)
    let pe = parent_edge[cur]
    if pe >= 0 {
      rev_edges.push(pe)
    }
    cur = parent[cur]
  }

  let nodes : Array[Int] = []
  for i = rev_nodes.length() - 1; i >= 0; i = i - 1 {
    nodes.push(rev_nodes[i])
  }
  let edge_ids : Array[Int] = []
  for i = rev_edges.length() - 1; i >= 0; i = i - 1 {
    edge_ids.push(rev_edges[i])
  }

  { found: true, cost: dist[dst], nodes, edge_ids }
}
