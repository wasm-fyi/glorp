// ============================================================================
// Sophisticated Lengauer-Tarjan O(m alpha(n)) Immediate Dominator Solver
// ============================================================================

priv struct DomTree {
  n : Int
  entry : Int
  reachable_count : Int
  dfs_order : Array[Int] // vertex[0..reachable_count-1] in DFS pre-order
  semi_num : Array[Int] // 0-based DFS pre-order number (-1 if unreachable)
  sdom : Array[Int] // vertex ID of semi-dominator (-1 if unreachable)
  idom : Array[Int] // immediate dominator vertex ID (-1 if unreachable, entry for entry)
  children : Array[Array[Int]] // dominator tree children
  tin : Array[Int] // Euler tour entry time on dom tree
  tout : Array[Int] // Euler tour exit time on dom tree
  depth : Array[Int] // depth in dominator tree
  dsu_compressions : Int
}

fn DomTree::dominates(self : DomTree, a : Int, b : Int) -> Bool {
  if self.semi_num[a] < 0 || self.semi_num[b] < 0 {
    return false
  }
  self.tin[a] <= self.tin[b] && self.tout[b] <= self.tout[a]
}

fn DomTree::strictly_dominates(self : DomTree, a : Int, b : Int) -> Bool {
  a != b && self.dominates(a, b)
}

/// Computes the exact immediate dominator tree using Lengauer-Tarjan's
/// size-balanced, path-compressed `eval`/`link` DSU (O(m alpha(n)) time).
fn compute_lengauer_tarjan(cfg : Cfg) -> DomTree {
  let n = cfg.n
  let entry = cfg.entry

  // DFS numbering (0-based; -1 means unvisited/unreachable; index `n` is sentinel)
  let nil = n
  let semi = Array::make(n + 1, -1)
  let vertex : Array[Int] = []
  let parent = Array::make(n, -1)

  fn dfs(u : Int) -> Unit {
    let idx = vertex.length()
    semi[u] = idx
    vertex.push(u)
    let succs = cfg.succ[u]
    for i = 0; i < succs.length(); i = i + 1 {
      let v = succs[i]
      if semi[v] == -1 {
        parent[v] = u
        dfs(v)
      }
    }
  }

  dfs(entry)
  let rc = vertex.length()

  // DSU arrays for Sophisticated Eval/Link (with sentinel node `n` as nil-root)
  // Using 0..n-1 as real nodes and `n` as sentinel
  let ancestor = Array::make(n + 1, nil)
  let label = Array::make(n + 1, nil)
  let size = Array::make(n + 1, 1)
  let child = Array::make(n + 1, nil)
  size[nil] = 0

  for i = 0; i < rc; i = i + 1 {
    let v = vertex[i]
    label[v] = v
    ancestor[v] = nil
    child[v] = nil
    size[v] = 1
  }

  let mut compressions = 0

  // Path-compressing DSU with tail-recursive/iterative compress helper
  fn compress(v : Int) -> Unit {
    let a = ancestor[v]
    if ancestor[a] != nil {
      compress(a)
      compressions = compressions + 1
      if semi[label[a]] < semi[label[v]] {
        label[v] = label[a]
      }
      ancestor[v] = ancestor[a]
    }
  }

  fn eval(v : Int) -> Int {
    if ancestor[v] == nil {
      return label[v]
    }
    compress(v)
    if semi[label[ancestor[v]]] >= semi[label[v]] {
      label[v]
    } else {
      label[ancestor[v]]
    }
  }

  // Size-balanced link (Tarjan 1979 / Lengauer-Tarjan Section 4)
  fn link(v : Int, w : Int) -> Unit {
    let mut s = w
    while semi[label[w]] < semi[label[child[s]]] {
      if size[s] + size[child[child[s]]] >= 2 * size[child[s]] {
        ancestor[child[s]] = s
        child[s] = child[child[s]]
      } else {
        size[child[s]] = size[s]
        ancestor[s] = child[s]
        s = child[s]
      }
    }
    label[s] = label[w]
    size[v] = size[v] + size[w]
    if size[v] < 2 * size[w] {
      let tmp = s
      s = child[v]
      child[v] = tmp
    }
    while s != nil {
      ancestor[s] = v
      s = child[s]
    }
  }

  let bucket : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  let dom = Array::make(n, -1)
  let sdom_vertex = Array::make(n, -1)

  // Step 2 & 3: reverse DFS pre-order semi-dominator computation
  for i = rc - 1; i >= 1; i = i - 1 {
    let w = vertex[i]
    let p = parent[w]
    let preds = cfg.pred[w]
    for pi = 0; pi < preds.length(); pi = pi + 1 {
      let v = preds[pi]
      if semi[v] == -1 {
        continue
      }
      let u = eval(v)
      if semi[u] < semi[w] {
        semi[w] = semi[u]
      }
    }
    let sd = vertex[semi[w]]
    sdom_vertex[w] = sd
    bucket[sd].push(w)
    link(p, w)

    let bp = bucket[p]
    for bi = 0; bi < bp.length(); bi = bi + 1 {
      let v = bp[bi]
      let u = eval(v)
      dom[v] = if semi[u] < semi[v] { u } else { p }
    }
    bucket[p].clear()
  }

  // Step 4: explicit immediate dominator resolution in DFS pre-order
  dom[entry] = entry
  sdom_vertex[entry] = entry
  for i = 1; i < rc; i = i + 1 {
    let w = vertex[i]
    if dom[w] != vertex[semi[w]] {
      dom[w] = dom[dom[w]]
    }
  }

  // Build Dominator Tree adjacency & Euler tour intervals for O(1) dominance queries
  let children : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  for i = 1; i < rc; i = i + 1 {
    let w = vertex[i]
    children[dom[w]].push(w)
  }

  let tin = Array::make(n, -1)
  let tout = Array::make(n, -1)
  let depth = Array::make(n, -1)
  let mut timer = 0

  fn euler_dfs(u : Int, d : Int) -> Unit {
    timer = timer + 1
    tin[u] = timer
    depth[u] = d
    let ch = children[u]
    for i = 0; i < ch.length(); i = i + 1 {
      euler_dfs(ch[i], d + 1)
    }
    tout[u] = timer
  }

  euler_dfs(entry, 0)

  {
    n,
    entry,
    reachable_count: rc,
    dfs_order: vertex,
    semi_num: semi,
    sdom: sdom_vertex,
    idom: dom,
    children,
    tin,
    tout,
    depth,
    dsu_compressions: compressions,
  }
}
