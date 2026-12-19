// ============================================================================
// Graph-Aware K-mer Seeding (Crossing L-Edges) & Topological Seed Chaining DP
// ============================================================================

let seed_k : Int = 9

struct GraphSeedHit {
  node_id : Int
  node_off : Int
  topo_rank : Int
  graph_coord : Int
}

struct SeedMatch {
  q_pos : Int
  node_id : Int
  node_off : Int
  topo_rank : Int
  graph_coord : Int
}

struct SeedChain {
  score : Int
  start_topo : Int
  end_topo : Int
  anchor_diag : Int // expected (q_pos - graph_coord)
  seed_count : Int
}

struct GraphSeedIndex {
  table : @hashmap.HashMap[Int, Array[GraphSeedHit]]
  total_seeds : Int
}

fn encode_base_2bit(b : Byte) -> Int {
  match b {
    b'A' => 0
    b'C' => 1
    b'G' => 2
    _ => 3
  }
}

fn insert_seed(
  table : @hashmap.HashMap[Int, Array[GraphSeedHit]],
  kmer : Int,
  hit : GraphSeedHit,
) -> Unit {
  match table.get(kmer) {
    Some(bucket) =>
      if bucket.length() < 16 {
        bucket.push(hit)
      }
    None => {
      let arr : Array[GraphSeedHit] = Array::new(capacity=4)
      arr.push(hit)
      table.set(kmer, arr)
    }
  }
}

/// Recursive DFS collecting junction-spanning k-mers crossing GFA L-edges
fn dfs_edge_kmers(
  vg : VgGraph,
  table : @hashmap.HashMap[Int, Array[GraphSeedHit]],
  start_node : Int,
  start_off : Int,
  cur_node : Int,
  cur_off : Int,
  cur_kmer : Int,
  rem : Int,
  count_ref : Ref[Int],
) -> Unit {
  if rem == 0 {
    let sn = vg.nodes[start_node]
    insert_seed(table, cur_kmer, {
      node_id: start_node,
      node_off: start_off,
      topo_rank: sn.topo_rank,
      graph_coord: sn.min_coord + start_off,
    })
    count_ref.val = count_ref.val + 1
    return
  }
  let node = vg.nodes[cur_node]
  let seq = node.seq
  if cur_off < seq.length() {
    let next_kmer = (cur_kmer << 2) | encode_base_2bit(seq[cur_off])
    dfs_edge_kmers(
      vg,
      table,
      start_node,
      start_off,
      cur_node,
      cur_off + 1,
      next_kmer,
      rem - 1,
      count_ref,
    )
  } else {
    let succs = node.succs
    for i = 0; i < succs.length(); i = i + 1 {
      dfs_edge_kmers(
        vg,
        table,
        start_node,
        start_off,
        succs[i],
        0,
        cur_kmer,
        rem,
        count_ref,
      )
    }
  }
}

/// Build graph-aware k-mer seed index (intra-node + cross-edge junction k-mers).
fn build_graph_seed_index(vg : VgGraph) -> GraphSeedIndex {
  let table : @hashmap.HashMap[Int, Array[GraphSeedHit]] = @hashmap.new(capacity=2048)
  let count_ref : Ref[Int] = { val: 0 }
  let mask = (1 << (2 * seed_k)) - 1

  for u = 0; u < vg.nodes.length(); u = u + 1 {
    let node = vg.nodes[u]
    let seq = node.seq
    let slen = seq.length()

    // 1. Fast rolling intra-node k-mers
    if slen >= seed_k {
      let mut kmer = 0
      for i = 0; i < slen; i = i + 1 {
        kmer = ((kmer << 2) | encode_base_2bit(seq[i])) & mask
        if i + 1 >= seed_k {
          let off = i + 1 - seed_k
          insert_seed(table, kmer, {
            node_id: u,
            node_off: off,
            topo_rank: node.topo_rank,
            graph_coord: node.min_coord + off,
          })
          count_ref.val = count_ref.val + 1
        }
      }
    }

    // 2. Junction-spanning k-mers crossing outgoing GFA L-edges
    if node.succs.length() > 0 {
      let start_pos = if slen >= seed_k { slen - seed_k + 1 } else { 0 }
      for off = start_pos; off < slen; off = off + 1 {
        dfs_edge_kmers(vg, table, u, off, u, off, 0, seed_k, count_ref)
      }
    }
  }

  { table, total_seeds: count_ref.val }
}

fn abs_int(x : Int) -> Int {
  if x < 0 { -x } else { x }
}

/// Find graph seeds for `query` and run colinear topological seed chaining DP
/// using a typed function-reference gap penalty callback `chain_gap_cost`.
fn chain_query_seeds(
  idx : GraphSeedIndex,
  query : Bytes,
  chain_gap_cost : (Int, Int) -> Int,
) -> SeedChain {
  let qlen = query.length()
  let mask = (1 << (2 * seed_k)) - 1
  let matches : Array[SeedMatch] = Array::new(capacity=192)

  // Sample overlapping seeds every 2 bp for high sensitivity across SNPs & indels
  let mut kmer = 0
  for i = 0; i < qlen; i = i + 1 {
    kmer = ((kmer << 2) | encode_base_2bit(query[i])) & mask
    if i + 1 >= seed_k {
      let qpos = i + 1 - seed_k
      if (qpos & 1) == 0 || qpos == qlen - seed_k {
        match idx.table.get(kmer) {
          Some(hits) =>
            for h = 0; h < hits.length(); h = h + 1 {
              let hit = hits[h]
              matches.push({
                q_pos: qpos,
                node_id: hit.node_id,
                node_off: hit.node_off,
                topo_rank: hit.topo_rank,
                graph_coord: hit.graph_coord,
              })
            }
          None => ()
        }
      }
    }
  }

  let m = matches.length()
  if m == 0 {
    return { score: 0, start_topo: 0, end_topo: 0, anchor_diag: 0, seed_count: 0 }
  }

  // Sort matches by (topo_rank, graph_coord, q_pos) using insertion/shell sort
  let mut gap = m / 2
  while gap > 0 {
    for i = gap; i < m; i = i + 1 {
      let cur = matches[i]
      let mut j = i
      while j >= gap {
        let prev = matches[j - gap]
        let prev_gt = prev.topo_rank > cur.topo_rank ||
          (prev.topo_rank == cur.topo_rank && prev.graph_coord > cur.graph_coord) ||
          (prev.topo_rank == cur.topo_rank &&
          prev.graph_coord == cur.graph_coord &&
          prev.q_pos > cur.q_pos)
        if prev_gt {
          matches[j] = prev
          j = j - gap
        } else {
          break
        }
      }
      matches[j] = cur
    }
    gap = gap / 2
  }

  // Colinear chaining DP with bounded predecessor window (minimap2 / vg-giraffe style)
  let dp = Array::make(m, seed_k * 2)
  let parent = Array::make(m, -1)
  let cnt = Array::make(m, 1)

  let mut best_i = 0
  let mut best_score = dp[0]

  for i = 1; i < m; i = i + 1 {
    let mi = matches[i]
    let lookback_start = if i > 48 { i - 48 } else { 0 }
    for j = i - 1; j >= lookback_start; j = j - 1 {
      let mj = matches[j]
      let dq = mi.q_pos - mj.q_pos
      let dg = mi.graph_coord - mj.graph_coord
      if dq <= 0 || dq > 96 {
        continue
      }
      if dg <= 0 || dg > 112 {
        continue
      }
      if mi.topo_rank < mj.topo_rank {
        continue
      }
      let pen = chain_gap_cost(dq, dg)
      let gain = if dq < seed_k { dq * 2 } else { seed_k * 2 }
      let cand = dp[j] + gain - pen
      if cand > dp[i] {
        dp[i] = cand
        parent[i] = j
        cnt[i] = cnt[j] + 1
      }
    }
    if dp[i] > best_score {
      best_score = dp[i]
      best_i = i
    }
  }

  // Trace back chain bounds and median diagonal offset (q_pos - graph_coord)
  let mut cur = best_i
  let mut min_topo = matches[cur].topo_rank
  let max_topo = matches[cur].topo_rank
  let mut diag_sum = 0
  let mut steps = 0
  while cur >= 0 {
    let mc = matches[cur]
    if mc.topo_rank < min_topo {
      min_topo = mc.topo_rank
    }
    diag_sum = diag_sum + (mc.q_pos - mc.graph_coord)
    steps = steps + 1
    cur = parent[cur]
  }
  let anchor_diag = if steps > 0 { diag_sum / steps } else { 0 }

  {
    score: best_score,
    start_topo: min_topo,
    end_topo: max_topo,
    anchor_diag,
    seed_count: cnt[best_i],
  }
}
