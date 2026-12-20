// 2-Sided Fiduccia-Mattheyses (FM) Vertex-Separator Refinement & Multilevel Uncoarsening

/// Compute separator-gain score via typed function reference:
/// positive gain = reduction in separator weight, with mild balance tie-breaker
pub fn fm_balance_scorer(
  vwgt_v : Int,
  pull_cost : Int,
  w_dest : Int,
  w_other : Int,
) -> Int {
  let raw_gain = vwgt_v - pull_cost
  let bal_bonus = if w_dest < w_other { 1 } else { 0 }
  raw_gain * 4 + bal_bonus
}

/// Remove redundant separator vertices (those with no neighbors in Part0 or no neighbors in Part1)
fn prune_redundant_separator(g : CsrGraph, part : Array[Int]) -> Unit {
  let n = g.n
  let mut w0 = 0
  let mut w1 = 0
  for u = 0; u < n; u = u + 1 {
    if part[u] == 0 {
      w0 = w0 + g.vwgt[u]
    } else if part[u] == 1 {
      w1 = w1 + g.vwgt[u]
    }
  }
  for u = 0; u < n; u = u + 1 {
    if part[u] != 2 {
      continue
    }
    let mut has0 = false
    let mut has1 = false
    for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
      let pv = part[g.adjncy[e]]
      if pv == 0 {
        has0 = true
      } else if pv == 1 {
        has1 = true
      }
    }
    if !has0 && !has1 {
      if w0 <= w1 {
        part[u] = 0
        w0 = w0 + g.vwgt[u]
      } else {
        part[u] = 1
        w1 = w1 + g.vwgt[u]
      }
    } else if !has1 {
      part[u] = 0
      w0 = w0 + g.vwgt[u]
    } else if !has0 {
      part[u] = 1
      w1 = w1 + g.vwgt[u]
    }
  }
}

/// 2-Sided Fiduccia-Mattheyses vertex-separator refinement (METIS FM_2WayNodeRefine2Sided)
pub fn fm_refine_separator(
  g : CsrGraph,
  part : Array[Int],
  max_passes : Int,
  scorer : (Int, Int, Int, Int) -> Int,
) -> Unit {
  let n = g.n
  if n <= 4 {
    return
  }
  prune_redundant_separator(g, part)

  let ed0 = Array::make(n, 0)
  let ed1 = Array::make(n, 0)
  let max_part_w = (g.total_vwgt * 62) / 100 + 2

  for _pass = 0; _pass < max_passes; _pass = _pass + 1 {
    // Recompute ed0, ed1, part weights, and active separator vertex list
    let mut w0 = 0
    let mut w1 = 0
    let mut w2 = 0
    let sep_list : Array[Int] = []
    let in_sep = Array::make(n, false)

    for u = 0; u < n; u = u + 1 {
      ed0[u] = 0
      ed1[u] = 0
      let pu = part[u]
      if pu == 0 {
        w0 = w0 + g.vwgt[u]
      } else if pu == 1 {
        w1 = w1 + g.vwgt[u]
      } else {
        w2 = w2 + g.vwgt[u]
        sep_list.push(u)
        in_sep[u] = true
      }
    }
    for u = 0; u < n; u = u + 1 {
      let mut s0 = 0
      let mut s1 = 0
      for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
        let v = g.adjncy[e]
        let pv = part[v]
        if pv == 0 {
          s0 = s0 + g.vwgt[v]
        } else if pv == 1 {
          s1 = s1 + g.vwgt[v]
        }
      }
      ed0[u] = s0
      ed1[u] = s1
    }

    if sep_list.is_empty() {
      break
    }

    let locked = Array::make(n, false)
    let undo_v : Array[Int] = []
    let undo_old_p : Array[Int] = []

    let init_w2 = w2
    let mut best_w2 = w2
    let mut best_bal = (w0 - w1).abs()
    let mut best_undo_len = 0
    let mut no_improve = 0
    let max_no_improve = 12

    for _step = 0; _step < n; _step = _step + 1 {
      // Select highest-scoring legal unlocked separator move (v -> 0 or v -> 1)
      let mut best_v = -1
      let mut best_dest = -1
      let mut best_score = -1_000_000_000

      for idx = 0; idx < sep_list.length(); idx = idx + 1 {
        let v = sep_list[idx]
        if part[v] != 2 || locked[v] {
          continue
        }
        let vw = g.vwgt[v]
        // Try moving v: Sep -> Part0 (pulls Part1 neighbors into Sep)
        if w0 + vw <= max_part_w && w1 - ed1[v] > 0 {
          let sc0 = scorer(vw, ed1[v], w0, w1)
          if sc0 > best_score {
            best_score = sc0
            best_v = v
            best_dest = 0
          }
        }
        // Try moving v: Sep -> Part1 (pulls Part0 neighbors into Sep)
        if w1 + vw <= max_part_w && w0 - ed0[v] > 0 {
          let sc1 = scorer(vw, ed0[v], w1, w0)
          if sc1 > best_score {
            best_score = sc1
            best_v = v
            best_dest = 1
          }
        }
      }

      if best_v < 0 {
        break
      }

      // Execute move: best_v goes from Sep (2) -> best_dest
      let v = best_v
      let dest = best_dest
      let other = 1 - dest
      let vw = g.vwgt[v]

      locked[v] = true
      undo_v.push(v)
      undo_old_p.push(2)
      part[v] = dest
      w2 = w2 - vw
      if dest == 0 {
        w0 = w0 + vw
      } else {
        w1 = w1 + vw
      }

      // Update neighbors of v and pull any `other`-side neighbors into Sep
      for e = g.xadj[v]; e < g.xadj[v + 1]; e = e + 1 {
        let u = g.adjncy[e]
        if dest == 0 {
          ed0[u] = ed0[u] + vw
        } else {
          ed1[u] = ed1[u] + vw
        }
        if part[u] == other {
          let uw = g.vwgt[u]
          undo_v.push(u)
          undo_old_p.push(other)
          part[u] = 2
          locked[u] = true
          if other == 0 {
            w0 = w0 - uw
          } else {
            w1 = w1 - uw
          }
          w2 = w2 + uw
          if !in_sep[u] {
            in_sep[u] = true
            sep_list.push(u)
          }
          // Notify neighbors of u that u left `other`
          for e2 = g.xadj[u]; e2 < g.xadj[u + 1]; e2 = e2 + 1 {
            let z = g.adjncy[e2]
            if other == 0 {
              ed0[z] = ed0[z] - uw
            } else {
              ed1[z] = ed1[z] - uw
            }
          }
        }
      }

      let cur_bal = (w0 - w1).abs()
      if w2 < best_w2 || (w2 == best_w2 && cur_bal < best_bal) {
        best_w2 = w2
        best_bal = cur_bal
        best_undo_len = undo_v.length()
        no_improve = 0
      } else {
        no_improve = no_improve + 1
        if no_improve >= max_no_improve {
          break
        }
      }
    }

    // Roll back moves beyond best prefix state
    let mut k = undo_v.length() - 1
    while k >= best_undo_len {
      part[undo_v[k]] = undo_old_p[k]
      k = k - 1
    }

    if best_w2 >= init_w2 {
      break
    }
  }
  prune_redundant_separator(g, part)
}

/// Recursive multilevel uncoarsening: solve coarsest separator, project & FM-refine at every level
pub fn multilevel_vertex_separator(
  g : CsrGraph,
  coarsen_limit : Int,
  rng : Ref[UInt64],
  scorer : (Int, Int, Int, Int) -> Int,
) -> Array[Int] {
  let stack = build_coarsen_hierarchy(g, coarsen_limit, rng)
  uncoarsen_and_refine(stack, rng, scorer)
}

fn uncoarsen_and_refine(
  stack : CoarsenStack,
  rng : Ref[UInt64],
  scorer : (Int, Int, Int, Int) -> Int,
) -> Array[Int] {
  match stack {
    Base(cg) => {
      let part = initial_vertex_separator(cg, rng)
      fm_refine_separator(cg, part, 6, scorer)
      part
    }
    Step(fine_g, cmap, coarser) => {
      let c_part = uncoarsen_and_refine(coarser, rng, scorer)
      let f_part = Array::make(fine_g.n, 2)
      for u = 0; u < fine_g.n; u = u + 1 {
        f_part[u] = c_part[cmap[u]]
      }
      fm_refine_separator(fine_g, f_part, 5, scorer)
      f_part
    }
  }
}
