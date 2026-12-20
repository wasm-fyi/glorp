pub struct DualEdge {
  to_face : Int
  primal_eid : Int
  weight : Int64
}

pub struct DualGraph {
  num_faces : Int
  adj : Array[Array[DualEdge]]
  edge_map : @hashmap.HashMap[UInt64, Int]
  self_loops : Int
}

pub fn DualGraph::from_dcel(dcel : DCEL) -> DualGraph {
  let nf = dcel.faces.length()
  let adj : Array[Array[DualEdge]] = Array::makei(nf, fn(_i) { [] })
  let edge_map : @hashmap.HashMap[UInt64, Int] = @hashmap.new()
  let mut self_loops = 0
  let num_primal = dcel.half_edges.length() / 2
  for eid = 0; eid < num_primal; eid = eid + 1 {
    let h0 = dcel.half_edges[eid * 2]
    let h1 = dcel.half_edges[eid * 2 + 1]
    let f0 = h0.face
    let f1 = h1.face
    let w = h0.weight
    if f0 == f1 {
      self_loops += 1
    }
    adj[f0].push({ to_face: f1, primal_eid: eid, weight: w })
    if f0 != f1 {
      adj[f1].push({ to_face: f0, primal_eid: eid, weight: w })
    }
    let a = if f0 < f1 { f0 } else { f1 }
    let b = if f0 < f1 { f1 } else { f0 }
    let key = (a.to_uint64() << 32) | b.to_uint64()
    let prev_cnt = match edge_map.get(key) {
      Some(c) => c
      None => 0
    }
    edge_map.set(key, prev_cnt + 1)
  }
  { num_faces: nf, adj, edge_map, self_loops }
}

// Walk dual BFS from outer face, compute eccentricities, tree edges, and dual shortest-path tree
pub fn DualGraph::analyze(self : DualGraph, outer_face : Int) -> UInt64 {
  let nf = self.num_faces
  let dist = Array::make(nf, -1)
  let q : @deque.Deque[Int] = @deque.new()
  dist[outer_face] = 0
  q.push_back(outer_face)
  let mut bfs_order_hash = 14695981039346656037UL
  let mut max_depth = 0
  let mut tree_edges = 0
  while !q.is_empty() {
    let f = match q.pop_front() {
      Some(x) => x
      None => break
    }
    bfs_order_hash = fnv_step(bfs_order_hash, f.to_uint64())
    bfs_order_hash = fnv_step(bfs_order_hash, dist[f].to_uint64())
    let nbrs = self.adj[f]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let nf_id = nbrs[i].to_face
      if dist[nf_id] == -1 {
        dist[nf_id] = dist[f] + 1
        if dist[nf_id] > max_depth {
          max_depth = dist[nf_id]
        }
        tree_edges += 1
        q.push_back(nf_id)
      }
    }
  }

  // Weighted dual Dijkstra from outer_face using a compact binary min-heap
  let inf = 4611686018427387903L
  let wdist = Array::make(nf, inf)
  let heap_f : Array[Int] = []
  let heap_d : Array[Int64] = []
  wdist[outer_face] = 0L
  heap_f.push(outer_face)
  heap_d.push(0L)

  while heap_f.length() > 0 {
    let u = heap_f[0]
    let du = heap_d[0]
    let last_idx = heap_f.length() - 1
    let lf = heap_f[last_idx]
    let ld = heap_d[last_idx]
    let _ = heap_f.pop()
    let _ = heap_d.pop()
    if last_idx > 0 {
      heap_f[0] = lf
      heap_d[0] = ld
      let mut idx = 0
      let len = heap_f.length()
      while true {
        let l = idx * 2 + 1
        let r = idx * 2 + 2
        let mut best = idx
        if l < len && heap_d[l] < heap_d[best] {
          best = l
        }
        if r < len && heap_d[r] < heap_d[best] {
          best = r
        }
        if best == idx {
          break
        }
        let tf = heap_f[idx]
        let td = heap_d[idx]
        heap_f[idx] = heap_f[best]
        heap_d[idx] = heap_d[best]
        heap_f[best] = tf
        heap_d[best] = td
        idx = best
      }
    }
    if du != wdist[u] {
      continue
    }
    let nbrs = self.adj[u]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let e = nbrs[i]
      let nd = du + e.weight
      if nd < wdist[e.to_face] {
        wdist[e.to_face] = nd
        heap_f.push(e.to_face)
        heap_d.push(nd)
        let mut idx = heap_f.length() - 1
        while idx > 0 {
          let p = (idx - 1) / 2
          if heap_d[p] <= heap_d[idx] {
            break
          }
          let tf = heap_f[idx]
          let td = heap_d[idx]
          heap_f[idx] = heap_f[p]
          heap_d[idx] = heap_d[p]
          heap_f[p] = tf
          heap_d[p] = td
          idx = p
        }
      }
    }
  }

  let mut h = bfs_order_hash
  h = fnv_step(h, max_depth.to_uint64())
  h = fnv_step(h, tree_edges.to_uint64())
  h = fnv_step(h, self.self_loops.to_uint64())
  h = fnv_step(h, self.edge_map.length().to_uint64())
  for i = 0; i < nf; i = i + 1 {
    h = fnv_step(h, wdist[i].reinterpret_as_uint64())
    h = fnv_step(h, self.adj[i].length().to_uint64())
  }
  mix64(h)
}
