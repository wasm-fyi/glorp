///|
pub struct BipartitionEntry {
  clade : UInt
  size : Int
  support : Int
}

///|
pub struct CladeSpace {
  clades : Array[UInt] // sorted by popcount ascending
  clade_to_idx : Map[UInt, Int]
  bipartition_support : Map[UInt, Int]
  all_mask : UInt
}

///|
/// Extract bipartitions from all parsed gene trees, expand with single-taxon leaves
/// and greedy consensus completions, and sort candidate clades by size.
pub fn build_candidate_clade_space(trees : Array[ParsedTree]) -> CladeSpace {
  let all_mask = all_taxa_mask()
  let bip_freq : Map[UInt, Int] = {}
  let clade_set : Map[UInt, Int] = {}

  // Always include all singletons and full taxon set
  for t = 0; t < N_TAXA; t = t + 1 {
    clade_set.set(1U << t, 1000)
  }
  clade_set.set(all_mask, 1000)

  for g = 0; g < trees.length(); g = g + 1 {
    let tr = trees[g]
    let obs = tr.observed_mask
    let missing = all_mask ^ obs
    for i = 0; i < tr.nodes.length(); i = i + 1 {
      let nd = tr.nodes[i]
      let m = nd.clade_mask
      if m == 0U || m == obs {
        continue
      }
      let can = canonical_bipartition(m, obs)
      let prev = match bip_freq.get(can) {
        Some(v) => v
        None => 0
      }
      bip_freq.set(can, prev + 1)

      // Map incomplete gene-tree clade into full taxon space (both direct and +missing)
      let comp = obs ^ m
      clade_set.set(m, 1)
      clade_set.set(comp, 1)
      if missing != 0U {
        clade_set.set(m | missing, 1)
        clade_set.set(comp | missing, 1)
      }
    }
  }

  // Sort observed nontrivial bipartitions by frequency descending and add greedy pairs
  let entries : Array[BipartitionEntry] = []
  bip_freq.each(fn(k, v) {
    let sz = popcount_u32(k)
    if sz >= 2 && sz <= N_TAXA - 2 {
      entries.push({ clade: k, size: sz, support: v })
    }
  })
  entries.sort_by(fn(a, b) { b.support - a.support })

  // Include complements of top-supported bipartitions & pairwise disjoint unions of frequent clades
  let top_limit = if entries.length() < 48 { entries.length() } else { 48 }
  for i = 0; i < top_limit; i = i + 1 {
    let c = entries[i].clade
    clade_set.set(c, 1)
    clade_set.set(all_mask ^ c, 1)
    for j = i + 1; j < top_limit; j = j + 1 {
      let c2 = entries[j].clade
      if (c & c2) == 0U {
        let u = c | c2
        clade_set.set(u, 1)
        clade_set.set(all_mask ^ u, 1)
      }
    }
  }

  let clades : Array[UInt] = []
  clade_set.each(fn(k, _v) { clades.push(k) })
  clades.sort_by(fn(a, b) {
    let pa = popcount_u32(a)
    let pb = popcount_u32(b)
    if pa != pb {
      pa - pb
    } else if a < b {
      -1
    } else if a > b {
      1
    } else {
      0
    }
  })

  let clade_to_idx : Map[UInt, Int] = {}
  for i = 0; i < clades.length(); i = i + 1 {
    clade_to_idx.set(clades[i], i)
  }

  { clades, clade_to_idx, bipartition_support: bip_freq, all_mask }
}
