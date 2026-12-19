///|
/// Succinct tree-sequence (tskit-compatible) tables: Nodes, Edges, Sites, Mutations,
/// plus Poisson mutation placement and marginal-tree sweep statistics (pi, theta_w, TMRCA).
pub struct EdgeRecord {
  left : Int
  right : Int
  parent : Int
  child : Int
}

///|
pub struct SiteRecord {
  pos : Int
  ancestral : Int
}

///|
pub struct MutationRecord {
  site : Int
  node : Int
  derived : Int
}

///|
pub struct TreeSequence {
  node_times : Array[Double]
  node_is_sample : Array[Bool]
  edges : Array[EdgeRecord]
  sites : Array[SiteRecord]
  mutations : Array[MutationRecord]
  genome_len : Int
  n_samples : Int
}

///|
pub fn TreeSequence::new(genome_len : Int, n_samples : Int) -> TreeSequence {
  let node_times : Array[Double] = []
  let node_is_sample : Array[Bool] = []
  for i = 0; i < n_samples; i = i + 1 {
    node_times.push(0.0)
    node_is_sample.push(true)
  }
  {
    node_times,
    node_is_sample,
    edges: [],
    sites: [],
    mutations: [],
    genome_len,
    n_samples,
  }
}

///|
pub fn TreeSequence::add_internal_node(
  self : TreeSequence,
  time : Double,
) -> Int {
  let id = self.node_times.length()
  self.node_times.push(time)
  self.node_is_sample.push(false)
  id
}

///|
pub fn TreeSequence::add_edge(
  self : TreeSequence,
  left : Int,
  right : Int,
  parent : Int,
  child : Int,
) -> Unit {
  if left >= right {
    return
  }
  let n = self.edges.length()
  // Coalesce adjacent identical (parent, child) edges to keep edge table succinct
  if n > 0 {
    let last = self.edges[n - 1]
    if last.parent == parent && last.child == child && last.right == left {
      self.edges[n - 1] = { left: last.left, right, parent, child }
      return
    }
  }
  self.edges.push({ left, right, parent, child })
}

///|
/// Drop Poisson mutations along all edges of the tree sequence.
pub fn TreeSequence::sprinkle_mutations(
  self : TreeSequence,
  mu_per_bp_gen : Double,
  rng : Ref[UInt64],
  next_u : (Ref[UInt64]) -> Double,
) -> Unit {
  let edge_muts : Array[(Int, Int)] = [] // (pos, child_node)
  for e = 0; e < self.edges.length(); e = e + 1 {
    let edge = self.edges[e]
    let dt = self.node_times[edge.parent] - self.node_times[edge.child]
    let span = (edge.right - edge.left).to_double()
    let lambda = mu_per_bp_gen * span * dt
    if lambda > 0.0 {
      // Knuth Poisson sampler for small lambda, Gaussian approx if large
      let mut k = 0
      if lambda < 25.0 {
        let l_exp = @math.exp(-lambda)
        let mut p = 1.0
        while true {
          k = k + 1
          p = p * next_u(rng)
          if p <= l_exp {
            break
          }
        }
        k = k - 1
      } else {
        k = lambda.to_int()
      }
      for _m = 0; _m < k; _m = _m + 1 {
        let pos = edge.left + (next_u(rng) * span).to_int()
        let clamped_pos = if pos >= edge.right { edge.right - 1 } else { pos }
        edge_muts.push((clamped_pos, edge.child))
      }
    }
  }

  // Sort mutations by genomic position
  sort_mut_events(edge_muts, 0, edge_muts.length() - 1)

  let mut prev_pos = -1
  let mut site_id = -1
  for i = 0; i < edge_muts.length(); i = i + 1 {
    let (pos, node) = edge_muts[i]
    if pos != prev_pos {
      site_id = self.sites.length()
      self.sites.push({ pos, ancestral: 0 })
      prev_pos = pos
    }
    self.mutations.push({ site: site_id, node, derived: 1 })
  }
}

///|
fn sort_mut_events(
  arr : Array[(Int, Int)],
  lo : Int,
  hi : Int,
) -> Unit {
  if lo >= hi {
    return
  }
  let pivot = arr[(lo + hi) >> 1].0
  let mut i = lo
  let mut j = hi
  while i <= j {
    while arr[i].0 < pivot {
      i = i + 1
    }
    while arr[j].0 > pivot {
      j = j - 1
    }
    if i <= j {
      let tmp = arr[i]
      arr[i] = arr[j]
      arr[j] = tmp
      i = i + 1
      j = j - 1
    }
  }
  if lo < j {
    sort_mut_events(arr, lo, j)
  }
  if i < hi {
    sort_mut_events(arr, i, hi)
  }
}

///|
fn sort_edge_idx(
  edges : Array[EdgeRecord],
  idxs : FixedArray[Int],
  by_left : Bool,
  lo : Int,
  hi : Int,
) -> Unit {
  if lo >= hi {
    return
  }
  let mid_e = edges[idxs[(lo + hi) >> 1]]
  let pkey = if by_left { mid_e.left } else { mid_e.right }
  let mut i = lo
  let mut j = hi
  while i <= j {
    while (if by_left { edges[idxs[i]].left } else { edges[idxs[i]].right }) <
      pkey {
      i = i + 1
    }
    while (if by_left { edges[idxs[j]].left } else { edges[idxs[j]].right }) >
      pkey {
      j = j - 1
    }
    if i <= j {
      let tmp = idxs[i]
      idxs[i] = idxs[j]
      idxs[j] = tmp
      i = i + 1
      j = j - 1
    }
  }
  if lo < j {
    sort_edge_idx(edges, idxs, by_left, lo, j)
  }
  if i < hi {
    sort_edge_idx(edges, idxs, by_left, i, hi)
  }
}

///|
/// Sweep marginal trees left-to-right across [0, genome_len), computing:
/// (tree_count, mean_tmrca, pairwise_diversity_pi, watterson_theta).
pub fn TreeSequence::compute_popgen_stats(
  self : TreeSequence,
) -> (Int, Double, Double, Double) {
  let n_edges = self.edges.length()
  let n_nodes = self.node_times.length()
  if n_edges == 0 {
    return (0, 0.0, 0.0, 0.0)
  }

  let in_order = FixedArray::make(n_edges, 0)
  let out_order = FixedArray::make(n_edges, 0)
  for i = 0; i < n_edges; i = i + 1 {
    in_order[i] = i
    out_order[i] = i
  }
  sort_edge_idx(self.edges, in_order, true, 0, n_edges - 1)
  sort_edge_idx(self.edges, out_order, false, 0, n_edges - 1)

  let parent = FixedArray::make(n_nodes, -1)
  let samples_below = FixedArray::make(n_nodes, 0)
  for i = 0; i < self.n_samples; i = i + 1 {
    samples_below[i] = 1
  }

  let mut in_ptr = 0
  let mut out_ptr = 0
  let mut mut_ptr = 0
  let mut pos = 0
  let mut tree_count = 0
  let mut tmrca_weighted = 0.0
  let mut pairwise_diffs = 0.0
  let mut seg_sites = 0

  while pos < self.genome_len {
    while out_ptr < n_edges && self.edges[out_order[out_ptr]].right == pos {
      let e = self.edges[out_order[out_ptr]]
      let delta = samples_below[e.child]
      let mut p = e.parent
      while p != -1 {
        samples_below[p] = samples_below[p] - delta
        p = parent[p]
      }
      parent[e.child] = -1
      out_ptr = out_ptr + 1
    }
    while in_ptr < n_edges && self.edges[in_order[in_ptr]].left == pos {
      let e = self.edges[in_order[in_ptr]]
      parent[e.child] = e.parent
      let delta = samples_below[e.child]
      let mut p = e.parent
      while p != -1 {
        samples_below[p] = samples_below[p] + delta
        p = parent[p]
      }
      in_ptr = in_ptr + 1
    }

    let next_in = if in_ptr < n_edges {
      self.edges[in_order[in_ptr]].left
    } else {
      self.genome_len
    }
    let next_out = if out_ptr < n_edges {
      self.edges[out_order[out_ptr]].right
    } else {
      self.genome_len
    }
    let next_pos = if next_in < next_out { next_in } else { next_out }

    if next_pos > pos {
      tree_count = tree_count + 1
      // Find root of sample 0 for this marginal tree
      let mut root = 0
      while parent[root] != -1 {
        root = parent[root]
      }
      let span = (next_pos - pos).to_double()
      tmrca_weighted = tmrca_weighted + self.node_times[root] * span

      // Score all mutations falling in [pos, next_pos)
      while mut_ptr < self.mutations.length() {
        let m = self.mutations[mut_ptr]
        let s_pos = self.sites[m.site].pos
        if s_pos >= next_pos {
          break
        }
        let k = samples_below[m.node]
        if k > 0 && k < self.n_samples {
          seg_sites = seg_sites + 1
          let kf = k.to_double()
          let nf = self.n_samples.to_double()
          pairwise_diffs = pairwise_diffs + 2.0 * kf * (nf - kf) / (nf * (nf - 1.0))
        }
        mut_ptr = mut_ptr + 1
      }
    }
    pos = next_pos
  }

  let l_f = self.genome_len.to_double()
  let mean_tmrca = tmrca_weighted / l_f
  let pi = pairwise_diffs / l_f
  let mut harm = 0.0
  for i = 1; i < self.n_samples; i = i + 1 {
    harm = harm + 1.0 / i.to_double()
  }
  let theta_w = seg_sites.to_double() / (l_f * harm)
  (tree_count, mean_tmrca, pi, theta_w)
}
