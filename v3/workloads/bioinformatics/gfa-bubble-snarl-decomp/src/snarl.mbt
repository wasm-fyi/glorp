// ============================================================================
// Snarl & Ultrabubble Decomposition, Nesting Tree, and Typed-Func-Ref Visitor
// ============================================================================

enum SnarlKind {
  Ultrabubble
  CyclicSnarl
  TippedSnarl
  ComplexSnarl
}

struct SnarlSite {
  id : Int
  start_side : Int
  end_side : Int
  kind : SnarlKind
  interior_segs : Array[Int]
  allele_count : Int
  min_bp : Int
  max_bp : Int
  has_inversion : Bool
}

struct SnarlNode {
  site : SnarlSite
  depth : Int
  children : Array[SnarlNode]
}

struct SnarlDecomposition {
  sites : Array[SnarlSite]
  roots : Array[SnarlNode]
  chain_count : Int
  ultrabubble_count : Int
  cyclic_count : Int
  tipped_count : Int
}

fn snarl_kind_code(k : SnarlKind) -> Int {
  match k {
    Ultrabubble => 1
    CyclicSnarl => 2
    TippedSnarl => 3
    ComplexSnarl => 4
  }
}

/// Verify whether `(start_side, end_side)` forms a valid 2-separated snarl
/// and classify its acyclicity and tip-freeness.
/// Returns a multivalue tuple: `(is_valid, is_acyclic, is_tip_free, has_inversion, interior_segs)`.
fn verify_snarl_candidate(
  graph : GfaGraph,
  start_side : Int,
  end_side : Int,
) -> (Bool, Bool, Bool, Bool, Array[Int]) {
  let num_segs = graph.segments.length()
  let num_sides = num_segs * 2
  let start_opp = start_side ^ 1
  let end_opp = end_side ^ 1

  let entered_side : Array[Bool] = Array::make(num_sides, false)
  let exited_side : Array[Bool] = Array::make(num_sides, false)
  let interior_seg_mark : Array[Bool] = Array::make(num_segs, false)
  let interior_segs : Array[Int] = Array::new(capacity=16)

  let q : @deque.Deque[Int] = @deque.new()

  // Seed BFS from gray neighbors of start_side and end_side
  let s_adj = graph.side_adj[start_side]
  for i = 0; i < s_adj.length(); i = i + 1 {
    let nb = s_adj[i]
    if nb == start_opp || nb == end_opp {
      return (false, false, false, false, interior_segs)
    }
    if not(entered_side[nb]) {
      entered_side[nb] = true
      q.push_back(nb)
    }
  }

  let e_adj = graph.side_adj[end_side]
  for i = 0; i < e_adj.length(); i = i + 1 {
    let nb = e_adj[i]
    if nb == start_opp || nb == end_opp {
      return (false, false, false, false, interior_segs)
    }
    if not(entered_side[nb]) {
      entered_side[nb] = true
      q.push_back(nb)
    }
  }

  let mut reached_end = false
  let mut reached_start = false
  let mut has_tip = false

  while not(q.is_empty()) {
    match q.pop_front() {
      Some(w) => {
        if w == start_opp || w == end_opp {
          return (false, false, false, false, interior_segs)
        }
        if w == end_side {
          reached_end = true
          continue
        }
        if w == start_side {
          reached_start = true
          continue
        }
        // w is an interior side: cross its black edge to w ^ 1
        let seg = w / 2
        if not(interior_seg_mark[seg]) {
          interior_seg_mark[seg] = true
          interior_segs.push(seg)
        }
        let exit_w = w ^ 1
        if not(exited_side[exit_w]) {
          exited_side[exit_w] = true
          let adj = graph.side_adj[exit_w]
          if adj.length() == 0 {
            has_tip = true
          }
          for i = 0; i < adj.length(); i = i + 1 {
            let nxt = adj[i]
            if nxt == start_opp || nxt == end_opp {
              return (false, false, false, false, interior_segs)
            }
            if not(entered_side[nxt]) {
              entered_side[nxt] = true
              q.push_back(nxt)
            }
          }
        }
      }
      None => ()
    }
  }

  if not(reached_end) && not(reached_start) {
    return (false, false, false, false, interior_segs)
  }

  // Require either non-empty interior segments or direct multi-edge bypass
  if interior_segs.length() == 0 {
    return (false, false, false, false, interior_segs)
  }

  // Verify bidirected acyclicity via 3-color DFS from start_side across interior
  // State per directed exit side `exit_w` (0=unvisited, 1=on-stack, 2=done)
  let color : Array[Int] = Array::make(num_sides, 0)
  let is_cyclic : Ref[Bool] = { val: false }
  let has_inv : Ref[Bool] = { val: false }

  fn dfs_dir(entry_side : Int) -> Unit {
    if entry_side == end_side || entry_side == start_side {
      return
    }
    let seg = entry_side / 2
    if not(interior_seg_mark[seg]) {
      return
    }
    // Check if segment is entered from '+' side (odd), indicating reverse orientation
    if (entry_side & 1) == 1 {
      has_inv.val = true
    }
    let exit_side = entry_side ^ 1
    if color[exit_side] == 1 {
      is_cyclic.val = true
      return
    }
    if color[exit_side] == 2 {
      return
    }
    color[exit_side] = 1
    let adj = graph.side_adj[exit_side]
    for i = 0; i < adj.length(); i = i + 1 {
      let nxt = adj[i]
      if nxt == end_side || nxt == start_side {
        continue
      }
      dfs_dir(nxt)
    }
    color[exit_side] = 2
  }

  for i = 0; i < s_adj.length(); i = i + 1 {
    dfs_dir(s_adj[i])
  }
  // Check any interior sides not reached from start_side (reverse-only tips)
  for i = 0; i < interior_segs.length(); i = i + 1 {
    let seg = interior_segs[i]
    if color[2 * seg] == 0 && color[2 * seg + 1] == 0 {
      has_tip = true
    }
  }

  let is_acyclic = not(is_cyclic.val)
  let is_tip_free = not(has_tip)
  (true, is_acyclic, is_tip_free, has_inv.val, interior_segs)
}

/// Bounded DFS enumerating allelic paths from `start_side` to `end_side` inside `interior`.
/// Returns multivalue `(allele_count, min_bp, max_bp)`.
fn enumerate_snarl_alleles(
  graph : GfaGraph,
  start_side : Int,
  end_side : Int,
  interior_segs : Array[Int],
) -> (Int, Int, Int) {
  let num_segs = graph.segments.length()
  let in_interior : Array[Bool] = Array::make(num_segs, false)
  for i = 0; i < interior_segs.length(); i = i + 1 {
    in_interior[interior_segs[i]] = true
  }

  let on_path : Array[Bool] = Array::make(num_segs, false)
  let allele_count : Ref[Int] = { val: 0 }
  let min_bp : Ref[Int] = { val: 1_000_000_000 }
  let max_bp : Ref[Int] = { val: 0 }

  fn walk(cur_exit : Int, bp : Int, depth : Int) -> Unit {
    if allele_count.val >= 32 || depth > 24 {
      return
    }
    let adj = graph.side_adj[cur_exit]
    for i = 0; i < adj.length(); i = i + 1 {
      let nxt_entry = adj[i]
      if nxt_entry == end_side {
        allele_count.val = allele_count.val + 1
        if bp < min_bp.val {
          min_bp.val = bp
        }
        if bp > max_bp.val {
          max_bp.val = bp
        }
      } else {
        let seg = nxt_entry / 2
        if in_interior[seg] && not(on_path[seg]) {
          on_path[seg] = true
          let seg_bp = graph.segments[seg].seq_len
          walk(nxt_entry ^ 1, bp + seg_bp, depth + 1)
          on_path[seg] = false
        }
      }
    }
  }

  walk(start_side, 0, 0)
  if allele_count.val == 0 {
    (0, 0, 0)
  } else {
    (allele_count.val, min_bp.val, max_bp.val)
  }
}

fn seg_subset(small : Array[Int], big : Array[Int]) -> Bool {
  if small.length() >= big.length() {
    return false
  }
  for i = 0; i < small.length(); i = i + 1 {
    let x = small[i]
    let mut found = false
    for j = 0; j < big.length(); j = j + 1 {
      if big[j] == x {
        found = true
        break
      }
    }
    if not(found) {
      return false
    }
  }
  true
}

fn is_valid_boundary_side(
  graph : GfaGraph,
  cactus : CactusGraph,
  side : Int,
) -> Bool {
  let seg = side / 2
  graph.side_adj[side].length() >= 2 || cactus.is_bridge[seg]
}

fn decompose_snarls(
  graph : GfaGraph,
  cactus : CactusGraph,
) -> SnarlDecomposition {
  let num_sides = graph.segments.length() * 2
  let candidates : Array[SnarlSite] = Array::new(capacity=32)

  // Use Cactus 2-ECC partitioning to enumerate valid boundary pairs
  for s1 = 0; s1 < num_sides; s1 = s1 + 1 {
    if not(is_valid_boundary_side(graph, cactus, s1)) {
      continue
    }
    let ecc1 = cactus.net_to_ecc[cactus.side_to_net[s1]]
    let net1 = cactus.side_to_net[s1]
    for s2 = s1 + 1; s2 < num_sides; s2 = s2 + 1 {
      if (s1 ^ 1) == s2 {
        continue
      }
      if not(is_valid_boundary_side(graph, cactus, s2)) {
        continue
      }
      let net2 = cactus.side_to_net[s2]
      if net1 == net2 {
        continue
      }
      let ecc2 = cactus.net_to_ecc[net2]
      if ecc1 != ecc2 {
        continue
      }

      let (ok, acyclic, tip_free, has_inv, interior) = verify_snarl_candidate(
        graph, s1, s2,
      )
      if not(ok) {
        continue
      }

      let kind = if acyclic && tip_free {
        Ultrabubble
      } else if not(acyclic) && tip_free {
        CyclicSnarl
      } else if acyclic && not(tip_free) {
        TippedSnarl
      } else {
        ComplexSnarl
      }

      let (alleles, min_bp, max_bp) = enumerate_snarl_alleles(
        graph, s1, s2, interior,
      )
      candidates.push({
        id: candidates.length(),
        start_side: s1,
        end_side: s2,
        kind,
        interior_segs: interior,
        allele_count: alleles,
        min_bp,
        max_bp,
        has_inversion: has_inv,
      })
    }
  }

  // Sort candidates by interior size ascending (insertion sort)
  for i = 1; i < candidates.length(); i = i + 1 {
    let key = candidates[i]
    let mut j = i - 1
    while j >= 0 &&
          candidates[j].interior_segs.length() > key.interior_segs.length() {
      candidates[j + 1] = candidates[j]
      j = j - 1
    }
    candidates[j + 1] = key
  }

  // Deduplicate sites with identical interior segment sets (keep tightest boundary)
  let sites : Array[SnarlSite] = Array::new(capacity=candidates.length())
  for i = 0; i < candidates.length(); i = i + 1 {
    let c = candidates[i]
    let mut dup = false
    for j = 0; j < sites.length(); j = j + 1 {
      let existing = sites[j]
      if existing.interior_segs.length() == c.interior_segs.length() {
        let mut same = true
        for k = 0; k < c.interior_segs.length(); k = k + 1 {
          let x = c.interior_segs[k]
          let mut found = false
          for m = 0; m < existing.interior_segs.length(); m = m + 1 {
            if existing.interior_segs[m] == x {
              found = true
              break
            }
          }
          if not(found) {
            same = false
            break
          }
        }
        if same {
          dup = true
          break
        }
      }
    }
    if not(dup) {
      sites.push({
        id: sites.length(),
        start_side: c.start_side,
        end_side: c.end_side,
        kind: c.kind,
        interior_segs: c.interior_segs,
        allele_count: c.allele_count,
        min_bp: c.min_bp,
        max_bp: c.max_bp,
        has_inversion: c.has_inversion,
      })
    }
  }

  // Build Snarl Nesting Tree: parent of site i is smallest j > i containing site i
  let n_sites = sites.length()
  let parent_idx : Array[Int] = Array::make(n_sites, -1)
  for i = 0; i < n_sites; i = i + 1 {
    for j = i + 1; j < n_sites; j = j + 1 {
      if seg_subset(sites[i].interior_segs, sites[j].interior_segs) {
        parent_idx[i] = j
        break
      }
    }
  }

  let child_lists : Array[Array[Int]] = Array::new(capacity=n_sites)
  for i = 0; i < n_sites; i = i + 1 {
    child_lists.push(Array::new(capacity=2))
  }
  for i = 0; i < n_sites; i = i + 1 {
    if parent_idx[i] >= 0 {
      child_lists[parent_idx[i]].push(i)
    }
  }

  fn build_snarl_node(idx : Int, depth : Int) -> SnarlNode {
    let ch : Array[SnarlNode] = Array::new(capacity=child_lists[idx].length())
    for k = 0; k < child_lists[idx].length(); k = k + 1 {
      ch.push(build_snarl_node(child_lists[idx][k], depth + 1))
    }
    { site: sites[idx], depth, children: ch }
  }

  let roots : Array[SnarlNode] = Array::new(capacity=n_sites)
  for i = 0; i < n_sites; i = i + 1 {
    if parent_idx[i] < 0 {
      roots.push(build_snarl_node(i, 0))
    }
  }

  // Count chains of consecutive root snarls sharing boundary segments
  let mut chain_count = 0
  let mut ultrabubble_count = 0
  let mut cyclic_count = 0
  let mut tipped_count = 0
  for i = 0; i < n_sites; i = i + 1 {
    match sites[i].kind {
      Ultrabubble => ultrabubble_count = ultrabubble_count + 1
      CyclicSnarl => cyclic_count = cyclic_count + 1
      TippedSnarl => tipped_count = tipped_count + 1
      ComplexSnarl => cyclic_count = cyclic_count + 1
    }
  }
  for i = 0; i < roots.length(); i = i + 1 {
    let s1 = roots[i].site
    let seg_end = s1.end_side / 2
    let mut chained = false
    for j = 0; j < roots.length(); j = j + 1 {
      if i != j && roots[j].site.start_side / 2 == seg_end {
        chained = true
        break
      }
    }
    if chained {
      chain_count = chain_count + 1
    }
  }

  {
    sites,
    roots,
    chain_count,
    ultrabubble_count,
    cyclic_count,
    tipped_count,
  }
}

/// Typed-function-reference traversal over the WasmGC Snarl Nesting Tree
fn visit_snarl_tree(
  nodes : Array[SnarlNode],
  visitor : (SnarlSite, Int) -> UInt64,
) -> UInt64 {
  let mut acc = 0x9E3779B97F4A7C15UL
  for i = 0; i < nodes.length(); i = i + 1 {
    let nd = nodes[i]
    acc = mix64(acc, visitor(nd.site, nd.depth))
    if nd.children.length() > 0 {
      acc = mix64(acc, visit_snarl_tree(nd.children, visitor))
    }
  }
  acc
}

/// Typed-function-reference traversal over the WasmGC Cactus Bridge-Tree
fn visit_bridge_tree(
  nodes : Array[BridgeTreeNode],
  depth : Int,
  visitor : (BridgeTreeNode, Int) -> UInt64,
) -> UInt64 {
  let mut acc = 0x517CC1B727220A95UL
  for i = 0; i < nodes.length(); i = i + 1 {
    let nd = nodes[i]
    acc = mix64(acc, visitor(nd, depth))
    for j = 0; j < nd.children.length(); j = j + 1 {
      let (bridge_sid, child) = nd.children[j]
      acc = mix64(acc, bridge_sid.to_uint64())
      acc = mix64(acc, visit_bridge_tree([child], depth + 1, visitor))
    }
  }
  acc
}
