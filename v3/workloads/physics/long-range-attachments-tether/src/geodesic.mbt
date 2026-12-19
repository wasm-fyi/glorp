// Multi-source Dijkstra surface geodesic tree builder with exception validation

pub suberror TetherError {
  NoPinnedAnchors
  DisconnectedVertex(Int)
}

priv struct HeapEntry {
  neg_dist : Double
  node : Int
}

impl Eq for HeapEntry with equal(self, other) {
  self.neg_dist == other.neg_dist && self.node == other.node
}

impl Compare for HeapEntry with compare(self, other) {
  if self.neg_dist < other.neg_dist {
    -1
  } else if self.neg_dist > other.neg_dist {
    1
  } else if self.node < other.node {
    -1
  } else if self.node > other.node {
    1
  } else {
    0
  }
}

/// Builds the GC geodesic attachment tree from all pinned vertices using PriorityQueue.
pub fn build_geodesic_tree(mesh : ClothMesh) -> Unit raise TetherError {
  let pq : @priority_queue.PriorityQueue[HeapEntry] = Default::default()
  let mut pin_count = 0

  for i = 0; i < mesh.n; i = i + 1 {
    if mesh.pinned[i] {
      mesh.geo[i].anchor = i
      mesh.geo[i].parent = i
      mesh.geo[i].geo_dist = 0.0
      mesh.geo[i].parent_dist = 0.0
      mesh.geo[i].depth = 0
      pq.push({ neg_dist: 0.0, node: i })
      pin_count = pin_count + 1
    } else {
      mesh.geo[i].anchor = -1
      mesh.geo[i].parent = -1
      mesh.geo[i].geo_dist = 1.0e18
      mesh.geo[i].parent_dist = 0.0
      mesh.geo[i].depth = 0
    }
  }

  if pin_count == 0 {
    raise TetherError::NoPinnedAnchors
  }

  mesh.topo_order.clear()
  let settled : Array[Bool] = Array::make(mesh.n, false)

  while !pq.is_empty() {
    let top = match pq.pop() {
      Some(v) => v
      None => break
    }
    let u = top.node
    if settled[u] {
      continue
    }
    settled[u] = true
    let d_u = mesh.geo[u].geo_dist
    if !mesh.pinned[u] {
      mesh.topo_order.push(u)
    }

    let nbrs = mesh.adj[u]
    for k = 0; k < nbrs.length(); k = k + 1 {
      let e = nbrs[k]
      let v = e.to
      let cand = d_u + e.dist
      if cand < mesh.geo[v].geo_dist {
        mesh.geo[v].geo_dist = cand
        mesh.geo[v].anchor = mesh.geo[u].anchor
        mesh.geo[v].parent = u
        mesh.geo[v].parent_dist = e.dist
        mesh.geo[v].depth = mesh.geo[u].depth + 1
        pq.push({ neg_dist: -cand, node: v })
      }
    }
  }

  for i = 0; i < mesh.n; i = i + 1 {
    if mesh.geo[i].anchor < 0 {
      raise TetherError::DisconnectedVertex(i)
    }
  }
}
