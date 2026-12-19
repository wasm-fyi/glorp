// ============================================================================
// Graph-CIGAR Traceback, Alignment Re-Verification & Haplotype Concordance
// ============================================================================

enum CigarKind {
  OpMatch
  OpMismatch
  OpIns
  OpDel
} derive(Eq)

struct CigarOp {
  kind : CigarKind
  len : Int
}

struct GraphAlignment {
  score : Int
  verified_score : Int
  node_path : Array[Int] // oriented vg node IDs traversed
  cigar : Array[CigarOp]
  matches : Int
  mismatches : Int
  indels : Int
  best_hap_id : Int
  best_hap_shared : Int
  used_inversion : Bool
}

fn push_cigar_rev(ops : Array[CigarOp], kind : CigarKind) -> Unit {
  let n = ops.length()
  if n > 0 && ops[n - 1].kind == kind {
    ops[n - 1] = { kind, len: ops[n - 1].len + 1 }
  } else {
    ops.push({ kind, len: 1 })
  }
}

/// Trace back the optimal affine-gap sequence-to-graph alignment across DAG
/// edges, verify score equivalence, and compute haplotype P-path concordance.
fn traceback_and_verify(
  vg : VgGraph,
  query : Bytes,
  grid : BandedDpGrid,
  scoring : ScoringModel,
  num_haps : Int,
) -> GraphAlignment {
  if grid.best_row < 0 || grid.best_score <= neg_inf / 2 {
    return {
      score: grid.best_score,
      verified_score: neg_inf,
      node_path: [],
      cigar: [],
      matches: 0,
      mismatches: 0,
      indels: 0,
      best_hap_id: -1,
      best_hap_shared: 0,
      used_inversion: false,
    }
  }

  let rev_cigar : Array[CigarOp] = Array::new(capacity=32)
  let rev_nodes : Array[Int] = Array::new(capacity=16)

  let mut cur_row = grid.best_row
  let mut cur_q = grid.qlen
  let mut cur_state = grid.best_state
  let mut matches = 0
  let mut mismatches = 0
  let mut indels = 0
  let mut last_vg_node = -1

  // Re-verify score directly along traced edits
  let gap_open = (scoring.gap_pen)(true)
  let gap_ext = (scoring.gap_pen)(false)
  let mut rescore = 0

  while cur_q > 0 && cur_row >= 0 {
    let sub_id = grid.row_sub[cur_row]
    let sn = grid.sub_nodes[sub_id]
    let vg_nid = sn.vg_node_id
    let off = grid.row_off[cur_row]
    let g_base = vg.nodes[vg_nid].seq[off]

    if vg_nid != last_vg_node {
      rev_nodes.push(vg_nid)
      last_vg_node = vg_nid
    }

    let cidx = cell_idx(grid.row_base[cur_row], grid.band_lo[cur_row], grid.band_hi[cur_row], cur_q)
    if cidx < 0 {
      break
    }

    if cur_state == 1 {
      // M state: consumes both g_base and query[cur_q - 1]
      let q_base = query[cur_q - 1]
      rescore = rescore + (scoring.subst)(g_base, q_base)
      if g_base == q_base {
        matches = matches + 1
        push_cigar_rev(rev_cigar, OpMatch)
      } else {
        mismatches = mismatches + 1
        push_cigar_rev(rev_cigar, OpMismatch)
      }
      let bt = grid.bt_m[cidx]
      let prev_st = bt & 7
      let pred_idx = bt >> 3
      cur_q = cur_q - 1
      if prev_st == 0 || cur_q == 0 {
        break
      }
      cur_state = prev_st
      if off > 0 {
        cur_row = cur_row - 1
      } else if pred_idx < sn.local_preds.length() {
        let ps = grid.sub_nodes[sn.local_preds[pred_idx]]
        cur_row = ps.row_start + ps.row_len - 1
      } else {
        break
      }
    } else if cur_state == 2 {
      // I state: consumes query base only (stays at cur_row)
      indels = indels + 1
      push_cigar_rev(rev_cigar, OpIns)
      let prev_st = grid.bt_i[cidx]
      if prev_st == 1 {
        rescore = rescore - gap_open
      } else {
        rescore = rescore - gap_ext
      }
      cur_q = cur_q - 1
      cur_state = prev_st
    } else {
      // D state: consumes graph base only (moves to pred_row at same cur_q)
      indels = indels + 1
      push_cigar_rev(rev_cigar, OpDel)
      let bt = grid.bt_d[cidx]
      let prev_st = bt & 7
      let pred_idx = bt >> 3
      if prev_st == 1 {
        rescore = rescore - gap_open
      } else {
        rescore = rescore - gap_ext
      }
      cur_state = prev_st
      if off > 0 {
        cur_row = cur_row - 1
      } else if pred_idx < sn.local_preds.length() {
        let ps = grid.sub_nodes[sn.local_preds[pred_idx]]
        cur_row = ps.row_start + ps.row_len - 1
      } else {
        break
      }
    }
  }

  // Reverse traced node path and CIGAR into forward genomic order
  let node_path : Array[Int] = Array::new(capacity=rev_nodes.length())
  let mut used_inv = false
  for i = rev_nodes.length() - 1; i >= 0; i = i - 1 {
    let nid = rev_nodes[i]
    node_path.push(nid)
    if vg.nodes[nid].is_rev {
      used_inv = true
    }
  }

  let cigar : Array[CigarOp] = Array::new(capacity=rev_cigar.length())
  for i = rev_cigar.length() - 1; i >= 0; i = i - 1 {
    cigar.push(rev_cigar[i])
  }

  // Haplotype concordance: count shared oriented segments against each GFA P haplotype
  let mut best_hap = 0
  let mut best_shared = -1
  for h = 0; h < num_haps; h = h + 1 {
    let hbit = 1 << h
    let mut shared = 0
    for i = 0; i < node_path.length(); i = i + 1 {
      if (vg.nodes[node_path[i]].hap_mask & hbit) != 0 {
        shared = shared + 1
      }
    }
    if shared > best_shared {
      best_shared = shared
      best_hap = h
    }
  }

  {
    score: grid.best_score,
    verified_score: rescore,
    node_path,
    cigar,
    matches,
    mismatches,
    indels,
    best_hap_id: best_hap,
    best_hap_shared: best_shared,
    used_inversion: used_inv,
  }
}
