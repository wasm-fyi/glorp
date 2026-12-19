///|
pub struct CentroidDecomp {
  n : Int
  root_centroid : Int
  c_parent : Array[Int]
  c_level : Array[Int]
  max_level : Int
  /// dist_to_anc[u][lvl] = weighted distance from u to its ancestor at centroid level `lvl`
  dist_to_anc : Array[Array[Int]]
  /// Exact counts of unordered vertex pairs (u, v) at hop lengths 3, 5, 8, 12
  path_hist_counts : Array[Int64]
}

///|
fn compute_sizes_iter(
  tree : Tree,
  start : Int,
  removed : Array[Bool],
  parent : Array[Int],
  sub_size : Array[Int],
  order : Array[Int],
) -> Int {
  order.clear()
  let stack : Array[(Int, Int)] = [(start, -1)]
  while !stack.is_empty() {
    let (u, p) = stack.pop().unwrap()
    parent[u] = p
    sub_size[u] = 1
    order.push(u)
    let edges = tree.adj[u]
    for i = 0; i < edges.length(); i = i + 1 {
      let v = edges[i].to
      if v != p && !removed[v] {
        stack.push((v, u))
      }
    }
  }
  for i = order.length() - 1; i >= 1; i = i - 1 {
    let u = order[i]
    let p = parent[u]
    if p >= 0 {
      sub_size[p] = sub_size[p] + sub_size[u]
    }
  }
  sub_size[start]
}

///|
fn find_centroid(
  tree : Tree,
  start : Int,
  total : Int,
  removed : Array[Bool],
  parent : Array[Int],
  sub_size : Array[Int],
) -> Int {
  let mut curr = start
  let mut prev = -1
  let half = total / 2
  while true {
    let mut moved = false
    let edges = tree.adj[curr]
    for i = 0; i < edges.length(); i = i + 1 {
      let v = edges[i].to
      if v != prev && !removed[v] && v != parent[curr] && sub_size[v] > half {
        prev = curr
        curr = v
        moved = true
        break
      }
    }
    if !moved {
      return curr
    }
  }
  curr
}

///|
/// Collects hop distances and weighted distances from `centroid` in a single subtree `child`.
fn collect_subtree_dists(
  tree : Tree,
  child : Int,
  centroid : Int,
  first_w : Int,
  lvl : Int,
  removed : Array[Bool],
  dist_to_anc : Array[Array[Int]],
  hop_buf : Array[Int],
) -> Unit {
  hop_buf.clear()
  let q : @deque.Deque[(Int, Int, Int, Int)] = @deque.from_array([])
  q.push_back((child, centroid, 1, first_w))
  while !q.is_empty() {
    match q.pop_front() {
      Some((u, p, hops, wdist)) => {
        dist_to_anc[u][lvl] = wdist
        hop_buf.push(hops)
        let edges = tree.adj[u]
        for i = 0; i < edges.length(); i = i + 1 {
          let e = edges[i]
          if e.to != p && !removed[e.to] {
            q.push_back((e.to, u, hops + 1, wdist + e.weight))
          }
        }
      }
      None => break
    }
  }
}

///|
pub fn CentroidDecomp::build(tree : Tree) -> CentroidDecomp {
  let n = tree.n
  let removed = Array::make(n, false)
  let parent = Array::make(n, -1)
  let sub_size = Array::make(n, 0)
  let order : Array[Int] = []
  let c_parent = Array::make(n, -1)
  let c_level = Array::make(n, 0)
  let dist_to_anc : Array[Array[Int]] = Array::makei(n, fn(_i) {
    Array::make(20, 0)
  })

  // Target path-length queries in hop counts: 3, 5, 8, 12
  let targets = [3, 5, 8, 12]
  let max_k = 12
  let path_hist_counts = Array::make(targets.length(), 0L)
  let freq = Array::make(max_k + 1, 0)
  let touched : Array[Int] = []
  let hop_buf : Array[Int] = []

  // Iterative work queue of (component_entry, centroid_parent, level)
  let work : @deque.Deque[(Int, Int, Int)] = @deque.from_array([])
  work.push_back((0, -1, 0))

  let mut root_centroid = 0
  let mut max_level = 0

  while !work.is_empty() {
    match work.pop_front() {
      Some((entry, cp, lvl)) => {
        let total = compute_sizes_iter(
          tree,
          entry,
          removed,
          parent,
          sub_size,
          order,
        )
        let c = find_centroid(tree, entry, total, removed, parent, sub_size)
        c_parent[c] = cp
        c_level[c] = lvl
        dist_to_anc[c][lvl] = 0
        if cp == -1 {
          root_centroid = c
        }
        if lvl > max_level {
          max_level = lvl
        }

        // Accumulate distance-frequency table across child subtrees of centroid `c`
        freq[0] = 1
        touched.clear()
        let edges = tree.adj[c]
        for i = 0; i < edges.length(); i = i + 1 {
          let e = edges[i]
          if !removed[e.to] {
            collect_subtree_dists(
              tree,
              e.to,
              c,
              e.weight,
              lvl,
              removed,
              dist_to_anc,
              hop_buf,
            )
            // Query against previously processed subtrees
            for j = 0; j < hop_buf.length(); j = j + 1 {
              let d = hop_buf[j]
              for t = 0; t < targets.length(); t = t + 1 {
                let need = targets[t] - d
                if need >= 0 && need <= max_k {
                  path_hist_counts[t] = path_hist_counts[t] +
                    freq[need].to_int64()
                }
              }
            }
            // Merge into frequency table
            for j = 0; j < hop_buf.length(); j = j + 1 {
              let d = hop_buf[j]
              if d <= max_k {
                if freq[d] == 0 {
                  touched.push(d)
                }
                freq[d] = freq[d] + 1
              }
            }
          }
        }
        // Reset touched frequency entries in O(touched)
        freq[0] = 0
        for i = 0; i < touched.length(); i = i + 1 {
          freq[touched[i]] = 0
        }

        removed[c] = true
        for i = 0; i < edges.length(); i = i + 1 {
          let v = edges[i].to
          if !removed[v] {
            work.push_back((v, c, lvl + 1))
          }
        }
      }
      None => break
    }
  }

  {
    n,
    root_centroid,
    c_parent,
    c_level,
    max_level,
    dist_to_anc,
    path_hist_counts,
  }
}
