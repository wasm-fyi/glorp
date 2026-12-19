///|
pub struct Token {
  sym : Int
  lex_hash : Int
}

///|
pub struct GlrParseResult {
  accepted : Bool
  tree_count : UInt64
  sppf_nodes : Int
  gss_nodes : Int
  gss_links : Int
  gss_merges : Int
  forest_hash : UInt64
}

///|
priv struct ReduceWork {
  from_node : GssNode
  prod_id : Int
  fixed_first_link : GssLink? // None = all paths, Some(lk) = limited to paths starting with lk
}

///|
/// Runs Tomita's GLR algorithm on `tokens` (which MUST end with `eof_sym`).
pub fn glr_parse(table : GlrTable, tokens : Array[Token]) -> GlrParseResult {
  let g = table.grammar
  let n_toks = tokens.length()
  let gss = GssGraph::new(n_toks)
  let forest = SppfForest::new()

  let (root_gss, _) = gss.get_or_create_node(0, 0)
  let mut accepted = false
  let mut accept_root : SppfNode? = None

  let num_nts = g.num_syms - g.num_terms

  for pos = 0; pos < n_toks; pos = pos + 1 {
    let tok = tokens[pos]
    let frontier_nodes : Array[GssNode] = []
    for _, node in gss.frontiers[pos] {
      frontier_nodes.push(node)
    }
    if frontier_nodes.length() == 0 {
      break
    }

    let reduce_queue : @deque.Deque[ReduceWork] = @deque.new()
    let shift_queue : Array[(GssNode, Int)] = []
    let seen_reduce : @hashset.HashSet[Int] = @hashset.new()

    for node in frontier_nodes {
      let acts = table.actions[node.state * g.num_terms + tok.sym]
      for act in acts {
        match act {
          Shift(next_st) => shift_queue.push((node, next_st))
          Reduce(pid) => {
            let rkey = (node.id << 12) | pid
            if !seen_reduce.contains(rkey) {
              seen_reduce.add(rkey)
              reduce_queue.push_back({ from_node: node, prod_id: pid, fixed_first_link: None })
            }
          }
          Accept => {
            accepted = true
            if node.links.length() > 0 {
              accept_root = Some(node.links[0].label)
            }
          }
        }
      }
    }

    // Actor + Reducer loop: process all reductions on frontier `pos`
    while !reduce_queue.is_empty() {
      let work = reduce_queue.pop_front().unwrap()
      let prod = g.prods[work.prod_id]
      let k = prod.rhs.length()
      let paths : Array[(GssNode, Array[SppfNode])] = match work.fixed_first_link {
        None => collect_gss_paths(work.from_node, k)
        Some(first_lk) =>
          if k == 0 {
            [(work.from_node, [])]
          } else {
            let tail_paths = collect_gss_paths(first_lk.target, k - 1)
            let out : Array[(GssNode, Array[SppfNode])] = []
            for tp in tail_paths {
              let (anc, tail_children) = tp
              tail_children.push(first_lk.label)
              out.push((anc, tail_children))
            }
            out
          }
      }

      for path in paths {
        let (anc, rhs_nodes) = path
        let nt_idx = prod.lhs - g.num_terms
        let goto_st = table.gotos[anc.state * num_nts + nt_idx]
        if goto_st < 0 {
          continue
        }
        let left_pos = anc.level
        let sppf_node = forest.build_reduction_sppf(
          prod.lhs,
          prod.id,
          left_pos,
          pos,
          rhs_nodes,
        )
        let (dest_node, is_new_node) = gss.get_or_create_node(pos, goto_st)
        let new_link_added = gss.add_link(dest_node, anc, sppf_node)

        if is_new_node {
          let acts = table.actions[dest_node.state * g.num_terms + tok.sym]
          for act in acts {
            match act {
              Shift(next_st) => shift_queue.push((dest_node, next_st))
              Reduce(pid) => {
                let rkey = (dest_node.id << 12) | pid
                if !seen_reduce.contains(rkey) {
                  seen_reduce.add(rkey)
                  reduce_queue.push_back({
                    from_node: dest_node,
                    prod_id: pid,
                    fixed_first_link: None,
                  })
                }
              }
              Accept => {
                accepted = true
                accept_root = Some(sppf_node)
              }
            }
          }
        } else if new_link_added {
          // Limited reductions on existing frontier nodes through the newly merged link!
          let acts = table.actions[dest_node.state * g.num_terms + tok.sym]
          let new_lk : GssLink = { target: anc, label: sppf_node }
          for act in acts {
            match act {
              Reduce(pid) => {
                if g.prods[pid].rhs.length() > 0 {
                  reduce_queue.push_back({
                    from_node: dest_node,
                    prod_id: pid,
                    fixed_first_link: Some(new_lk),
                  })
                }
              }
              Accept => {
                accepted = true
                accept_root = Some(sppf_node)
              }
              Shift(_) => ()
            }
          }
        }
      }
    }

    // Shifter: advance all frontier shifts onto pos + 1 (except EOF)
    if tok.sym == g.eof_sym {
      break
    }
    if shift_queue.length() > 0 {
      let term_sppf = forest.get_or_create_terminal(tok.sym, tok.lex_hash, pos)
      for sh in shift_queue {
        let (from_node, next_st) = sh
        let (next_node, _) = gss.get_or_create_node(pos + 1, next_st)
        let _ = gss.add_link(next_node, from_node, term_sppf)
      }
    }
  }

  let _ = root_gss
  match accept_root {
    Some(root) => {
      if accepted {
        let tc = count_parse_trees(root)
        let fh = hash_sppf_forest(forest, root)
        {
          accepted: true,
          tree_count: tc,
          sppf_nodes: forest.all_nodes.length(),
          gss_nodes: gss.next_id,
          gss_links: gss.link_count,
          gss_merges: gss.merge_count,
          forest_hash: fh,
        }
      } else {
        {
          accepted: false,
          tree_count: 0UL,
          sppf_nodes: forest.all_nodes.length(),
          gss_nodes: gss.next_id,
          gss_links: gss.link_count,
          gss_merges: gss.merge_count,
          forest_hash: 0UL,
        }
      }
    }
    None =>
      {
        accepted: false,
        tree_count: 0UL,
        sppf_nodes: forest.all_nodes.length(),
        gss_nodes: gss.next_id,
        gss_links: gss.link_count,
        gss_merges: gss.merge_count,
        forest_hash: 0UL,
      }
  }
}
