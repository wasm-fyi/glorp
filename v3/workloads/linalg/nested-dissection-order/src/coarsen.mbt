// Multilevel Heavy-Edge Matching (HEM) coarsening hierarchy in WasmGC

pub enum CoarsenStack {
  Base(CsrGraph)
  Step(CsrGraph, Array[Int], CoarsenStack) // fine graph, cmap (fine -> coarse), coarser stack
}

/// Heavy-Edge Matching coarsening: returns multi-value (coarse_graph, cmap)
pub fn coarsen_hem(g : CsrGraph, rng : Ref[UInt64]) -> (CsrGraph, Array[Int]) {
  let n = g.n
  let perm = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    perm[i] = i
  }
  // Deterministic Fisher-Yates shuffle to eliminate directional matching bias
  for i = n - 1; i > 0; i = i - 1 {
    let j = (splitmix64(rng) % (i + 1).to_uint64()).to_int()
    let tmp = perm[i]
    perm[i] = perm[j]
    perm[j] = tmp
  }

  let match_v = Array::make(n, -1)
  let cmap = Array::make(n, -1)
  let mut cn = 0
  let max_pair_w = (g.total_vwgt * 3) / 10 + 2

  for idx = 0; idx < n; idx = idx + 1 {
    let u = perm[idx]
    if match_v[u] != -1 {
      continue
    }
    let start = g.xadj[u]
    let end = g.xadj[u + 1]
    let mut best_v = -1
    let mut best_w = -1
    let mut best_vw = 1_000_000_000
    for e = start; e < end; e = e + 1 {
      let v = g.adjncy[e]
      if match_v[v] == -1 && g.vwgt[u] + g.vwgt[v] <= max_pair_w {
        let w = g.adjwgt[e]
        if w > best_w || (w == best_w && g.vwgt[v] < best_vw) {
          best_w = w
          best_vw = g.vwgt[v]
          best_v = v
        }
      }
    }
    if best_v >= 0 {
      match_v[u] = best_v
      match_v[best_v] = u
      cmap[u] = cn
      cmap[best_v] = cn
      cn = cn + 1
    } else {
      match_v[u] = u
      cmap[u] = cn
      cn = cn + 1
    }
  }

  // Group fine vertices by coarse vertex id (at most 2 fine vertices per coarse vertex)
  let c_first = Array::make(cn, -1)
  let c_second = Array::make(cn, -1)
  let cvwgt = Array::make(cn, 0)
  for u = 0; u < n; u = u + 1 {
    let cu = cmap[u]
    cvwgt[cu] = cvwgt[cu] + g.vwgt[u]
    if c_first[cu] == -1 {
      c_first[cu] = u
    } else {
      c_second[cu] = u
    }
  }

  // Contract edges in O(|V| + |E|) using timestamp + position markers
  let cxadj = Array::make(cn + 1, 0)
  let cadjncy : Array[Int] = []
  let cadjwgt : Array[Int] = []
  let stamp = Array::make(cn, -1)
  let pos = Array::make(cn, -1)

  for cu = 0; cu < cn; cu = cu + 1 {
    cxadj[cu] = cadjncy.length()
    let u1 = c_first[cu]
    let u2 = c_second[cu]

    // Scan edges of u1
    for e = g.xadj[u1]; e < g.xadj[u1 + 1]; e = e + 1 {
      let cv = cmap[g.adjncy[e]]
      if cv == cu {
        continue
      }
      if stamp[cv] != cu {
        stamp[cv] = cu
        pos[cv] = cadjncy.length()
        cadjncy.push(cv)
        cadjwgt.push(g.adjwgt[e])
      } else {
        cadjwgt[pos[cv]] = cadjwgt[pos[cv]] + g.adjwgt[e]
      }
    }

    // Scan edges of u2 (if matched pair)
    if u2 >= 0 {
      for e = g.xadj[u2]; e < g.xadj[u2 + 1]; e = e + 1 {
        let cv = cmap[g.adjncy[e]]
        if cv == cu {
          continue
        }
        if stamp[cv] != cu {
          stamp[cv] = cu
          pos[cv] = cadjncy.length()
          cadjncy.push(cv)
          cadjwgt.push(g.adjwgt[e])
        } else {
          cadjwgt[pos[cv]] = cadjwgt[pos[cv]] + g.adjwgt[e]
        }
      }
    }
  }
  cxadj[cn] = cadjncy.length()

  let cg : CsrGraph = {
    n: cn,
    xadj: cxadj,
    adjncy: cadjncy,
    vwgt: cvwgt,
    adjwgt: cadjwgt,
    total_vwgt: g.total_vwgt,
  }
  (cg, cmap)
}

/// Build recursive WasmGC coarsening hierarchy until n <= coarsen_limit
pub fn build_coarsen_hierarchy(
  g : CsrGraph,
  coarsen_limit : Int,
  rng : Ref[UInt64],
) -> CoarsenStack {
  if g.n <= coarsen_limit {
    return Base(g)
  }
  let (cg, cmap) = coarsen_hem(g, rng)
  if cg.n >= (g.n * 85) / 100 || cg.n <= 4 {
    return Step(g, cmap, Base(cg))
  }
  Step(g, cmap, build_coarsen_hierarchy(cg, coarsen_limit, rng))
}
