// Verification of Beygelzimer Cover Tree invariants (Covering, Separation) and brute-force k-NN oracle

fn collect_all_nodes(node : CoverNode, out : Array[CoverNode]) -> Unit {
  out.push(node)
  for i = 0; i < node.children.length(); i = i + 1 {
    collect_all_nodes(node.children[i], out)
  }
}

pub fn verify_cover_invariants(tree : CoverTree) -> (Bool, Int, Int) {
  let root = match tree.root {
    Some(r) => r
    None => return (false, 0, 0)
  }
  let all : Array[CoverNode] = Array(capacity=tree.size)
  collect_all_nodes(root, all)
  if all.length() != tree.size {
    return (false, 0, 0)
  }

  let mut covering_checks = 0
  let mut separation_checks = 0

  // 1. Covering invariant: every child c of parent p has d(p, c) <= 2^(c.level + 1)
  //    and c.level < p.level
  for i = 0; i < all.length(); i = i + 1 {
    let par = all[i]
    for j = 0; j < par.children.length(); j = j + 1 {
      let ch = par.children[j]
      if ch.level >= par.level {
        return (false, covering_checks, separation_checks)
      }
      let r = scale_radius(ch.level + 1)
      let d = par.pt.dist(ch.pt)
      if d > r + 1.0e-9 {
        return (false, covering_checks, separation_checks)
      }
      covering_checks += 1
    }
  }

  // 2. Separation invariant at each level i: all nodes present in C_i (level >= i)
  //    have pairwise distance > 2^i (unless coincident)
  let mut lvl = tree.min_level
  while lvl <= tree.max_level {
    let c_i : Array[CoverNode] = Array()
    for i = 0; i < all.length(); i = i + 1 {
      if all[i].level >= lvl {
        c_i.push(all[i])
      }
    }
    let sep_r = scale_radius(lvl)
    for a = 0; a < c_i.length(); a = a + 1 {
      for b = a + 1; b < c_i.length(); b = b + 1 {
        let d = c_i[a].pt.dist(c_i[b].pt)
        if d > 1.0e-12 && d <= sep_r - 1.0e-9 {
          return (false, covering_checks, separation_checks)
        }
        separation_checks += 1
      }
    }
    lvl += 1
  }

  (true, covering_checks, separation_checks)
}

pub fn brute_force_knn(
  pts : Array[Point],
  query : Point,
  k : Int,
) -> Array[KnnResult] {
  let dists : Array[KnnResult] = Array(capacity=pts.length())
  for i = 0; i < pts.length(); i = i + 1 {
    dists.push({ id: pts[i].id, dist: query.dist(pts[i]) })
  }
  // Partial selection sort for top-k
  let out : Array[KnnResult] = Array(capacity=k)
  for step = 0; step < k && step < dists.length(); step = step + 1 {
    let mut best_idx = step
    for j = step + 1; j < dists.length(); j = j + 1 {
      if dists[j].dist < dists[best_idx].dist {
        best_idx = j
      }
    }
    let tmp = dists[step]
    dists[step] = dists[best_idx]
    dists[best_idx] = tmp
    out.push(dists[step])
  }
  out
}
