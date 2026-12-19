pub struct Graph {
  n : Int
  adj : Array[Array[Int]]
  adj_mat : Array[Bool]
  deg : Array[Int]
  name_tag : Int
}

pub fn Graph::new(n : Int, name_tag : Int) -> Graph {
  let adj : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  let adj_mat : Array[Bool] = Array::make(n * n, false)
  let deg : Array[Int] = Array::make(n, 0)
  { n, adj, adj_mat, deg, name_tag }
}

pub fn Graph::add_edge(self : Graph, u : Int, v : Int) -> Unit {
  if u == v || u < 0 || v < 0 || u >= self.n || v >= self.n {
    return
  }
  let idx1 = u * self.n + v
  if self.adj_mat[idx1] {
    return
  }
  self.adj_mat[idx1] = true
  self.adj_mat[v * self.n + u] = true
  self.adj[u].push(v)
  self.adj[v].push(u)
  self.deg[u] += 1
  self.deg[v] += 1
}

pub fn Graph::has_edge(self : Graph, u : Int, v : Int) -> Bool {
  self.adj_mat[u * self.n + v]
}

pub fn Graph::permute(self : Graph, perm : Array[Int], tag : Int) -> Graph {
  let g = Graph::new(self.n, tag)
  for u = 0; u < self.n; u = u + 1 {
    let nu = perm[u]
    for i = 0; i < self.adj[u].length(); i = i + 1 {
      let v = self.adj[u][i]
      if u < v {
        g.add_edge(nu, perm[v])
      }
    }
  }
  g
}

pub fn mix64(x : UInt64) -> UInt64 {
  let mut z = x + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn fnv_step(h : UInt64, val : UInt64) -> UInt64 {
  (h ^ val) * 1099511628211UL
}
