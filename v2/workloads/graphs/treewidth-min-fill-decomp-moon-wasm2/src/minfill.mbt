// ============================================================================
// Min-Fill Greedy Vertex Elimination & Chordal Triangulation
// ============================================================================

priv struct ElimTree {
  n : Int
  order : Array[Int]
  elim_pos : Array[Int]
  bags : Array[Array[Int]]
  parent : Array[Int]
  children : Array[Array[Int]]
  root : Int
  treewidth : Int
  fill_edges : Int
}

fn sort_ints(arr : Array[Int]) -> Unit {
  let len = arr.length()
  for i = 1; i < len; i = i + 1 {
    let key = arr[i]
    let mut j = i - 1
    while j >= 0 && arr[j] > key {
      arr[j + 1] = arr[j]
      j = j - 1
    }
    arr[j + 1] = key
  }
}

fn compute_min_fill_tree(g : Graph) -> ElimTree {
  let n = g.n
  let mat : Array[Array[Bool]] = Array::makei(n, fn(i) {
    Array::makei(n, fn(j) { g.adj_mat[i][j] })
  })
  let alive = Array::make(n, true)
  let order : Array[Int] = []
  let elim_pos = Array::make(n, -1)
  let bags : Array[Array[Int]] = []
  let mut fill_edges = 0
  let mut max_bag = 0

  for step = 0; step < n; step = step + 1 {
    let mut best_v = -1
    let mut best_fill = 1000000000
    let mut best_deg = 1000000000

    for v = 0; v < n; v = v + 1 {
      if !alive[v] {
        continue
      }
      let nbrs : Array[Int] = []
      for u = 0; u < n; u = u + 1 {
        if alive[u] && mat[v][u] {
          nbrs.push(u)
        }
      }
      let deg = nbrs.length()
      let mut fill = 0
      for i = 0; i < deg; i = i + 1 {
        let a = nbrs[i]
        for j = i + 1; j < deg; j = j + 1 {
          let b = nbrs[j]
          if !mat[a][b] {
            fill = fill + 1
          }
        }
      }
      if fill < best_fill || (fill == best_fill && deg < best_deg) {
        best_fill = fill
        best_deg = deg
        best_v = v
      }
    }

    // Collect bag = {best_v} U N_alive(best_v)
    let bag : Array[Int] = [best_v]
    let nbrs : Array[Int] = []
    for u = 0; u < n; u = u + 1 {
      if alive[u] && mat[best_v][u] {
        nbrs.push(u)
        bag.push(u)
      }
    }
    sort_ints(bag)
    if bag.length() > max_bag {
      max_bag = bag.length()
    }
    bags.push(bag)
    order.push(best_v)
    elim_pos[best_v] = step

    // Triangulate neighborhood by adding fill-in edges
    for i = 0; i < nbrs.length(); i = i + 1 {
      let a = nbrs[i]
      for j = i + 1; j < nbrs.length(); j = j + 1 {
        let b = nbrs[j]
        if !mat[a][b] {
          mat[a][b] = true
          mat[b][a] = true
          fill_edges = fill_edges + 1
        }
      }
    }

    alive[best_v] = false
  }

  // Construct elimination tree: each bag i attaches to earliest-eliminated neighbor in bag \ {v_i}
  let parent = Array::make(n, -1)
  let children : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  let roots : Array[Int] = []

  for i = 0; i < n; i = i + 1 {
    let v = order[i]
    let bag = bags[i]
    let mut best_p = -1
    for j = 0; j < bag.length(); j = j + 1 {
      let u = bag[j]
      if u != v {
        let pu = elim_pos[u]
        if best_p == -1 || pu < best_p {
          best_p = pu
        }
      }
    }
    if best_p != -1 {
      parent[i] = best_p
      children[best_p].push(i)
    } else {
      roots.push(i)
    }
  }

  // Connect disconnected component roots under the final elimination root
  let root = roots[roots.length() - 1]
  for r = 0; r < roots.length() - 1; r = r + 1 {
    let c = roots[r]
    parent[c] = root
    children[root].push(c)
  }

  {
    n,
    order,
    elim_pos,
    bags,
    parent,
    children,
    root,
    treewidth: if max_bag > 0 { max_bag - 1 } else { 0 },
    fill_edges,
  }
}
