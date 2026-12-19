// ============================================================================
// WasmGC Union-Find Disjoint-Set Forest with Internal MST Difference Tracking
// ============================================================================

priv struct Component {
  mut parent : Int
  mut rank : Int
  mut size : Int
  mut int_diff : Double
  mut sum_r : Double
  mut sum_g : Double
  mut sum_b : Double
  mut min_x : Int
  mut max_x : Int
  mut min_y : Int
  mut max_y : Int
}

priv struct DisjointSet {
  comps : Array[Component]
  mut num_sets : Int
}

fn DisjointSet::from_image(img : RgbImage) -> DisjointSet {
  let w = img.width
  let h = img.height
  let comps : Array[Component] = Array(capacity=w * h)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      comps.push({
        parent: idx,
        rank: 0,
        size: 1,
        int_diff: 0.0,
        sum_r: img.r[idx],
        sum_g: img.g[idx],
        sum_b: img.b[idx],
        min_x: x,
        max_x: x,
        min_y: y,
        max_y: y,
      })
    }
  }
  { comps, num_sets: w * h }
}

fn DisjointSet::find(self : DisjointSet, x : Int) -> Int {
  let mut cur = x
  while self.comps[cur].parent != cur {
    let p = self.comps[cur].parent
    self.comps[cur].parent = self.comps[p].parent
    cur = p
  }
  cur
}

fn DisjointSet::join(self : DisjointSet, a : Int, b : Int, edge_w : Double) -> Int {
  let mut ra = self.find(a)
  let mut rb = self.find(b)
  if ra == rb {
    return ra
  }

  if self.comps[ra].rank < self.comps[rb].rank {
    let tmp = ra
    ra = rb
    rb = tmp
  }
  let ca = self.comps[ra]
  let cb = self.comps[rb]

  cb.parent = ra
  if ca.rank == cb.rank {
    ca.rank = ca.rank + 1
  }
  ca.size = ca.size + cb.size
  ca.int_diff = if edge_w > ca.int_diff {
    if edge_w > cb.int_diff { edge_w } else { cb.int_diff }
  } else {
    if ca.int_diff > cb.int_diff { ca.int_diff } else { cb.int_diff }
  }
  ca.sum_r = ca.sum_r + cb.sum_r
  ca.sum_g = ca.sum_g + cb.sum_g
  ca.sum_b = ca.sum_b + cb.sum_b
  if cb.min_x < ca.min_x { ca.min_x = cb.min_x }
  if cb.max_x > ca.max_x { ca.max_x = cb.max_x }
  if cb.min_y < ca.min_y { ca.min_y = cb.min_y }
  if cb.max_y > ca.max_y { ca.max_y = cb.max_y }

  self.num_sets = self.num_sets - 1
  ra
}
