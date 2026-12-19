///|
pub struct GeneTreeNodeTri {
  s1 : UInt
  s2 : UInt
  s3 : UInt
}

///|
pub struct GeneTreeIndex {
  nodes : Array[GeneTreeNodeTri]
  obs_mask : UInt
}

///|
pub fn index_gene_trees(trees : Array[ParsedTree]) -> Array[GeneTreeIndex] {
  let out : Array[GeneTreeIndex] = []
  for g = 0; g < trees.length(); g = g + 1 {
    let tr = trees[g]
    let obs = tr.observed_mask
    let tris : Array[GeneTreeNodeTri] = []
    for i = 0; i < tr.nodes.length(); i = i + 1 {
      let nd = tr.nodes[i]
      if nd.children.length() == 2 {
        let s1 = nd.children[0].clade_mask
        let s2 = nd.children[1].clade_mask
        let s3 = obs ^ nd.clade_mask
        if s1 != 0U && s2 != 0U && s3 != 0U {
          tris.push({ s1, s2, s3 })
        }
      }
    }
    out.push({ nodes: tris, obs_mask: obs })
  }
  out
}

///|
fn comb2(n : Int64) -> Int64 {
  if n < 2L {
    0L
  } else {
    (n * (n - 1L)) >> 1
  }
}

///|
fn node_quartet_match(
  s1 : UInt,
  s2 : UInt,
  s3 : UInt,
  a : UInt,
  b : UInt,
  r : UInt,
) -> Int64 {
  let a1 = popcount_u32(s1 & a).to_int64()
  let b1 = popcount_u32(s1 & b).to_int64()
  let r1 = popcount_u32(s1 & r).to_int64()

  let a2 = popcount_u32(s2 & a).to_int64()
  let b2 = popcount_u32(s2 & b).to_int64()
  let r2 = popcount_u32(s2 & r).to_int64()

  let a3 = popcount_u32(s3 & a).to_int64()
  let b3 = popcount_u32(s3 & b).to_int64()
  let r3 = popcount_u32(s3 & r).to_int64()

  // Quartet (x1 x2 | y z) anchored at the internal node where y and z diverge
  // and x1, x2 lie together in the remaining subtree.
  let k1 = comb2(a1) * (b2 * r3 + b3 * r2) +
    comb2(b1) * (a2 * r3 + a3 * r2) +
    comb2(r1) * (a2 * b3 + a3 * b2)
  let k2 = comb2(a2) * (b1 * r3 + b3 * r1) +
    comb2(b2) * (a1 * r3 + a3 * r1) +
    comb2(r2) * (a1 * b3 + a3 * b1)
  let k3 = comb2(a3) * (b1 * r2 + b2 * r1) +
    comb2(b3) * (a1 * r2 + a2 * r1) +
    comb2(r3) * (a1 * b2 + a2 * b1)
  k1 + k2 + k3
}

///|
pub struct QuartetCache {
  table : Map[UInt64, Int64]
  mut hits : Int
  mut misses : Int
}

///|
pub fn QuartetCache::new() -> QuartetCache {
  { table: {}, hits: 0, misses: 0 }
}

///|
fn canonical_tri_key(a : UInt, b : UInt, r : UInt) -> UInt64 {
  // Sort (a, b, r) canonically since quartet score of (A|B|R) is permutation-invariant
  let mut x = a
  let mut y = b
  let mut z = r
  if x > y {
    let t = x
    x = y
    y = t
  }
  if y > z {
    let t = y
    y = z
    z = t
  }
  if x > y {
    let t = x
    x = y
    y = t
  }
  (x.to_uint64() << 40) | (y.to_uint64() << 20) | z.to_uint64()
}

///|
pub fn score_tripartition(
  a : UInt,
  b : UInt,
  r : UInt,
  gene_indices : Array[GeneTreeIndex],
  cache : QuartetCache,
) -> Int64 {
  let key = canonical_tri_key(a, b, r)
  match cache.table.get(key) {
    Some(v) => {
      cache.hits = cache.hits + 1
      v
    }
    None => {
      cache.misses = cache.misses + 1
      let mut total = 0L
      for g = 0; g < gene_indices.length(); g = g + 1 {
        let gi = gene_indices[g]
        let ag = a & gi.obs_mask
        let bg = b & gi.obs_mask
        let rg = r & gi.obs_mask
        if ag == 0U || bg == 0U || rg == 0U {
          continue
        }
        for n = 0; n < gi.nodes.length(); n = n + 1 {
          let nd = gi.nodes[n]
          total = total + node_quartet_match(nd.s1, nd.s2, nd.s3, ag, bg, rg)
        }
      }
      cache.table.set(key, total)
      total
    }
  }
}

///|
pub struct AstralSolution {
  species_tree : PhyloNode
  optimal_quartet_score : Int64
  total_gene_quartets : Int64
  rf_distance : Int
  cache_hits : Int
  cache_misses : Int
  candidate_clades : Int
}

///|
fn count_tree_quartets(tr : GeneTreeIndex) -> Int64 {
  let m = popcount_u32(tr.obs_mask).to_int64()
  if m < 4L {
    0L
  } else {
    (m * (m - 1L) * (m - 2L) * (m - 3L)) / 24L
  }
}

///|
/// Bottom-up ASTRAL dynamic programming over candidate clade set X.
/// Returns multivalue/struct solution with reconstructed species tree.
pub fn solve_astral_dp(
  space : CladeSpace,
  gene_indices : Array[GeneTreeIndex],
  ref_model : SpeciesModel,
) -> AstralSolution {
  let n_clades = space.clades.length()
  let dp = FixedArray::make(n_clades, -1L)
  let best_left = FixedArray::make(n_clades, -1)
  let best_right = FixedArray::make(n_clades, -1)
  let cache = QuartetCache::new()

  // Group clade indices by popcount for fast subset decomposition
  let by_size : Array[Array[Int]] = []
  for _s = 0; _s <= N_TAXA; _s = _s + 1 {
    by_size.push([])
  }
  for i = 0; i < n_clades; i = i + 1 {
    let c = space.clades[i]
    let sz = popcount_u32(c)
    by_size[sz].push(i)
    if sz == 1 {
      dp[i] = 0L
    }
  }

  for sz = 2; sz <= N_TAXA; sz = sz + 1 {
    let bucket = by_size[sz]
    for bi = 0; bi < bucket.length(); bi = bi + 1 {
      let c_idx = bucket[bi]
      let c_mask = space.clades[c_idx]
      let r_mask = space.all_mask ^ c_mask
      let mut best_val = -1L
      let mut bl = -1
      let mut br = -1

      // Enumerate candidate left sub-clades A of size 1..sz/2 that are subsets of C
      let half = sz / 2
      for s_a = 1; s_a <= half; s_a = s_a + 1 {
        let s_b = sz - s_a
        let cand_a = by_size[s_a]
        for ai = 0; ai < cand_a.length(); ai = ai + 1 {
          let a_idx = cand_a[ai]
          let a_mask = space.clades[a_idx]
          if (a_mask & c_mask) != a_mask {
            continue
          }
          if dp[a_idx] < 0L {
            continue
          }
          let b_mask = c_mask ^ a_mask
          if s_a == s_b && a_mask > b_mask {
            continue
          }
          match space.clade_to_idx.get(b_mask) {
            Some(b_idx) => {
              if dp[b_idx] < 0L {
                continue
              }
              let w = if r_mask == 0U {
                0L
              } else {
                score_tripartition(a_mask, b_mask, r_mask, gene_indices, cache)
              }
              let cand_score = dp[a_idx] + dp[b_idx] + w
              if cand_score > best_val {
                best_val = cand_score
                bl = a_idx
                br = b_idx
              }
            }
            None => ()
          }
        }
      }

      // Fallback binary split if induced gene-tree space missed a split for C
      if best_val < 0L {
        let mut lsb = 0
        while lsb < N_TAXA && (c_mask & (1U << lsb)) == 0U {
          lsb = lsb + 1
        }
        let a_mask = 1U << lsb
        let b_mask = c_mask ^ a_mask
        let a_idx = match space.clade_to_idx.get(a_mask) {
          Some(v) => v
          None => 0
        }
        let b_idx = match space.clade_to_idx.get(b_mask) {
          Some(v) => v
          None => -1
        }
        if b_idx >= 0 && dp[b_idx] >= 0L {
          let w = if r_mask == 0U {
            0L
          } else {
            score_tripartition(a_mask, b_mask, r_mask, gene_indices, cache)
          }
          best_val = dp[a_idx] + dp[b_idx] + w
          bl = a_idx
          br = b_idx
        }
      }

      dp[c_idx] = best_val
      best_left[c_idx] = bl
      best_right[c_idx] = br
    }
  }

  let root_idx = match space.clade_to_idx.get(space.all_mask) {
    Some(v) => v
    None => n_clades - 1
  }

  let next_node_id : Ref[Int] = { val: 0 }
  fn build_tree(idx : Int) -> PhyloNode {
    let c_mask = space.clades[idx]
    let id = next_node_id.val
    next_node_id.val = id + 1
    let sz = popcount_u32(c_mask)
    if sz == 1 {
      let mut t = 0
      while t < N_TAXA && (c_mask & (1U << t)) == 0U {
        t = t + 1
      }
      return {
        id,
        taxon: t,
        branch_len: 1.0,
        children: [],
        clade_mask: c_mask,
      }
    }
    let l_idx = best_left[idx]
    let r_idx = best_right[idx]
    let lc = build_tree(l_idx)
    let rc = build_tree(r_idx)
    let can = canonical_bipartition(c_mask, space.all_mask)
    let sup = match space.bipartition_support.get(can) {
      Some(v) => v.to_double() / gene_indices.length().to_double()
      None => 0.5
    }
    {
      id,
      taxon: -1,
      branch_len: sup,
      children: [lc, rc],
      clade_mask: c_mask,
    }
  }

  let species_tree = build_tree(root_idx)

  // Compute Robinson-Foulds distance against ground-truth reference species tree
  let ref_bips : Map[UInt, Bool] = {}
  for i = 0; i < ref_model.branches.length(); i = i + 1 {
    let m = ref_model.branches[i].clade_mask
    let sz = popcount_u32(m)
    if sz >= 2 && sz <= N_TAXA - 2 {
      ref_bips.set(canonical_bipartition(m, space.all_mask), true)
    }
  }
  let inf_bips : Map[UInt, Bool] = {}
  fn collect_bips(nd : PhyloNode) -> Unit {
    let sz = popcount_u32(nd.clade_mask)
    if sz >= 2 && sz <= N_TAXA - 2 {
      inf_bips.set(canonical_bipartition(nd.clade_mask, space.all_mask), true)
    }
    for i = 0; i < nd.children.length(); i = i + 1 {
      collect_bips(nd.children[i])
    }
  }
  collect_bips(species_tree)

  let mut shared = 0
  inf_bips.each(fn(k, _v) {
    match ref_bips.get(k) {
      Some(_) => shared = shared + 1
      None => ()
    }
  })
  let rf_distance = ref_bips.length() + inf_bips.length() - 2 * shared

  // Note: unrooted binary tree quartet count = total gene quartets,
  // and each DP tripartition is anchored at an internal edge of the species tree,
  // which counts each satisfied gene-tree quartet across the species tree's N-3 edges.
  let mut total_gene_quartets = 0L
  for g = 0; g < gene_indices.length(); g = g + 1 {
    total_gene_quartets = total_gene_quartets + count_tree_quartets(gene_indices[g])
  }

  {
    species_tree,
    optimal_quartet_score: dp[root_idx],
    total_gene_quartets,
    rf_distance,
    cache_hits: cache.hits,
    cache_misses: cache.misses,
    candidate_clades: n_clades,
  }
}
