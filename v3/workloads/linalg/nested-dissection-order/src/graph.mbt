// Weighted CSR undirected graph representation, subgraph extraction, and FEM/FD mesh generators

pub struct CsrGraph {
  n : Int
  xadj : Array[Int]
  adjncy : Array[Int]
  vwgt : Array[Int]
  adjwgt : Array[Int]
  total_vwgt : Int
}

pub fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

/// Build symmetric deduplicated CSR graph from an undirected edge list
fn build_csr_from_edges(n : Int, adj_lists : Array[Array[Int]]) -> CsrGraph {
  let xadj = Array::make(n + 1, 0)
  let adjncy : Array[Int] = []
  let adjwgt : Array[Int] = []
  let vwgt = Array::make(n, 1)
  let seen = Array::make(n, -1)

  for u = 0; u < n; u = u + 1 {
    xadj[u] = adjncy.length()
    let nbrs = adj_lists[u]
    for k = 0; k < nbrs.length(); k = k + 1 {
      let v = nbrs[k]
      if v != u && v >= 0 && v < n && seen[v] != u {
        seen[v] = u
        adjncy.push(v)
        adjwgt.push(1)
      }
    }
  }
  xadj[n] = adjncy.length()
  { n, xadj, adjncy, vwgt, adjwgt, total_vwgt: n }
}

fn add_undirected(adj : Array[Array[Int]], u : Int, v : Int) -> Unit {
  if u != v {
    adj[u].push(v)
    adj[v].push(u)
  }
}

/// Extract induced weighted subgraph on vertex subset `nodes`
pub fn extract_subgraph(g : CsrGraph, nodes : Array[Int]) -> CsrGraph {
  let sn = nodes.length()
  let old_to_new = Array::make(g.n, -1)
  let vwgt = Array::make(sn, 1)
  let mut tot = 0
  for i = 0; i < sn; i = i + 1 {
    let u = nodes[i]
    old_to_new[u] = i
    vwgt[i] = g.vwgt[u]
    tot = tot + g.vwgt[u]
  }

  let xadj = Array::make(sn + 1, 0)
  let adjncy : Array[Int] = []
  let adjwgt : Array[Int] = []

  for i = 0; i < sn; i = i + 1 {
    xadj[i] = adjncy.length()
    let u = nodes[i]
    let start = g.xadj[u]
    let end = g.xadj[u + 1]
    for e = start; e < end; e = e + 1 {
      let nv = old_to_new[g.adjncy[e]]
      if nv >= 0 {
        adjncy.push(nv)
        adjwgt.push(g.adjwgt[e])
      }
    }
  }
  xadj[sn] = adjncy.length()
  { n: sn, xadj, adjncy, vwgt, adjwgt, total_vwgt: tot }
}

/// Mesh 1: 2D 9-point bilinear FEM grid (nx x ny) with two internal cutout holes
pub fn gen_perforated_fem_2d(nx : Int, ny : Int) -> CsrGraph {
  let id_map = Array::make(nx * ny, -1)
  let mut n = 0
  for y = 0; y < ny; y = y + 1 {
    for x = 0; x < nx; x = x + 1 {
      let in_hole1 = x >= 6 && x < 10 && y >= 6 && y < 10
      let in_hole2 = x >= 14 && x < 18 && y >= 13 && y < 17
      if !in_hole1 && !in_hole2 {
        id_map[y * nx + x] = n
        n = n + 1
      }
    }
  }

  let adj : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  for y = 0; y < ny; y = y + 1 {
    for x = 0; x < nx; x = x + 1 {
      let u = id_map[y * nx + x]
      if u < 0 {
        continue
      }
      // 9-point stencil neighbors (right, down, down-right, down-left)
      if x + 1 < nx {
        let v = id_map[y * nx + (x + 1)]
        if v >= 0 {
          add_undirected(adj, u, v)
        }
      }
      if y + 1 < ny {
        let v = id_map[(y + 1) * nx + x]
        if v >= 0 {
          add_undirected(adj, u, v)
        }
      }
      if x + 1 < nx && y + 1 < ny {
        let v = id_map[(y + 1) * nx + (x + 1)]
        if v >= 0 {
          add_undirected(adj, u, v)
        }
      }
      if x > 0 && y + 1 < ny {
        let v = id_map[(y + 1) * nx + (x - 1)]
        if v >= 0 {
          add_undirected(adj, u, v)
        }
      }
    }
  }
  build_csr_from_edges(n, adj)
}

/// Mesh 2: 2D triangulated cylindrical annulus mesh (rings x sectors) with alternating diagonals
pub fn gen_annulus_tri_2d(rings : Int, sectors : Int) -> CsrGraph {
  let n = rings * sectors
  let adj : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  for r = 0; r < rings; r = r + 1 {
    for s = 0; s < sectors; s = s + 1 {
      let u = r * sectors + s
      let s_next = (s + 1) % sectors
      let u_next = r * sectors + s_next
      add_undirected(adj, u, u_next)
      if r + 1 < rings {
        let v = (r + 1) * sectors + s
        let v_next = (r + 1) * sectors + s_next
        add_undirected(adj, u, v)
        if ((r + s) & 1) == 0 {
          add_undirected(adj, u, v_next)
        } else {
          add_undirected(adj, u_next, v)
        }
      }
    }
  }
  build_csr_from_edges(n, adj)
}

/// Mesh 3: 3D finite-difference stencil cube (nx x ny x nz) with axial + planar diagonal couplings
pub fn gen_stencil_3d(nx : Int, ny : Int, nz : Int) -> CsrGraph {
  let n = nx * ny * nz
  let adj : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  for z = 0; z < nz; z = z + 1 {
    for y = 0; y < ny; y = y + 1 {
      for x = 0; x < nx; x = x + 1 {
        let u = (z * ny + y) * nx + x
        if x + 1 < nx {
          add_undirected(adj, u, (z * ny + y) * nx + (x + 1))
        }
        if y + 1 < ny {
          add_undirected(adj, u, (z * ny + (y + 1)) * nx + x)
        }
        if z + 1 < nz {
          add_undirected(adj, u, ((z + 1) * ny + y) * nx + x)
        }
        if x + 1 < nx && y + 1 < ny {
          add_undirected(adj, u, (z * ny + (y + 1)) * nx + (x + 1))
        }
      }
    }
  }
  build_csr_from_edges(n, adj)
}
