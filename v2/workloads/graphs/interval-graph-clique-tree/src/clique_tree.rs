use crate::lex_bfs::ChordalPeo;
use core::arch::wasm32::*;
use petgraph::graph::{NodeIndex, UnGraph};

pub struct CliqueTreeResult {
    /// Maximal cliques, each sorted by vertex ID.
    pub cliques: Vec<Vec<usize>>,
    /// Tree edges `(c1, c2, intersection_size)`.
    pub tree_edges: Vec<(usize, usize, usize)>,
    pub total_tree_weight: usize,
}

/// SIMD128-accelerated bitset intersection cardinality between two sorted cliques
/// packed into 128-bit `v128` chunks.
fn simd_bitset_intersect_count(a: &[u64], b: &[u64]) -> usize {
    let mut total = 0usize;
    let mut i = 0;
    while i + 2 <= a.len() {
        let va = unsafe { v128_load(a.as_ptr().add(i) as *const v128) };
        let vb = unsafe { v128_load(b.as_ptr().add(i) as *const v128) };
        let and_v = v128_and(va, vb);
        let lo = i64x2_extract_lane::<0>(and_v) as u64;
        let hi = i64x2_extract_lane::<1>(and_v) as u64;
        total += (lo.count_ones() + hi.count_ones()) as usize;
        i += 2;
    }
    if i < a.len() {
        total += (a[i] & b[i]).count_ones() as usize;
    }
    total
}

/// Extract all maximal cliques from a verified PEO and build a maximum-weight clique tree.
pub fn build_clique_tree(n: usize, peo: &ChordalPeo) -> CliqueTreeResult {
    // Fulkerson-Gross / Rose-Tarjan-Lueker maximal clique extraction:
    // For each vertex v in reverse PEO order, candidate clique is {v} U R(v).
    // Track largest R(w) size seen whose min-pos right neighbor is v.
    let mut max_sub_size = vec![0usize; n];
    let mut cliques = Vec::new();

    // Iterate PEO forward: if w has u0(w) = v, then pos[w] < pos[v], so w updates max_sub_size[v] before v is tested.
    for &v in &peo.sigma {
        let rn = &peo.right_nbrs[v];
        if !rn.is_empty() {
            let u0 = rn[0];
            let cand_rn_len = rn.len();
            if cand_rn_len > max_sub_size[u0] {
                max_sub_size[u0] = cand_rn_len;
            }
        }
        // v's candidate {v} U R(v) is maximal iff no child w with u0(w)=v had |R(w)| == |R(v)| + 1
        if max_sub_size[v] < rn.len() + 1 {
            let mut clq = Vec::with_capacity(rn.len() + 1);
            clq.push(v);
            clq.extend_from_slice(rn);
            clq.sort_unstable();
            cliques.push(clq);
        }
    }

    // Sort cliques deterministically
    cliques.sort();
    let k = cliques.len();
    if k <= 1 {
        return CliqueTreeResult {
            cliques,
            tree_edges: Vec::new(),
            total_tree_weight: 0,
        };
    }

    // Pack each clique into 128-bit-aligned u64 bitsets for SIMD128 intersection weight matrix
    let words = ((n + 127) / 128) * 2;
    let mut bitsets = vec![0u64; k * words];
    for (ci, clq) in cliques.iter().enumerate() {
        let row = &mut bitsets[ci * words..(ci + 1) * words];
        for &v in clq {
            row[v >> 6] |= 1u64 << (v & 63);
        }
    }

    // Prim's maximum-weight spanning tree on the clique intersection graph using petgraph UnGraph
    let mut tree_graph = UnGraph::<usize, usize>::with_capacity(k, k.saturating_sub(1));
    for ci in 0..k {
        tree_graph.add_node(ci);
    }

    let mut in_tree = vec![false; k];
    let mut best_w = vec![0usize; k];
    let mut best_parent = vec![0usize; k];
    in_tree[0] = true;
    for j in 1..k {
        let w = simd_bitset_intersect_count(
            &bitsets[0..words],
            &bitsets[j * words..(j + 1) * words],
        );
        best_w[j] = w;
        best_parent[j] = 0;
    }

    let mut tree_edges = Vec::with_capacity(k - 1);
    let mut total_tree_weight = 0usize;

    for _ in 1..k {
        let mut pick = usize::MAX;
        let mut max_w = 0usize;
        for j in 0..k {
            if !in_tree[j] && (pick == usize::MAX || best_w[j] > max_w) {
                pick = j;
                max_w = best_w[j];
            }
        }
        if pick == usize::MAX {
            break;
        }
        in_tree[pick] = true;
        if max_w > 0 {
            let p = best_parent[pick];
            tree_graph.add_edge(NodeIndex::new(p), NodeIndex::new(pick), max_w);
            tree_edges.push((p, pick, max_w));
            total_tree_weight += max_w;
        }
        let pick_row = &bitsets[pick * words..(pick + 1) * words];
        for j in 0..k {
            if !in_tree[j] {
                let w = simd_bitset_intersect_count(pick_row, &bitsets[j * words..(j + 1) * words]);
                if w > best_w[j] {
                    best_w[j] = w;
                    best_parent[j] = pick;
                }
            }
        }
    }

    let _ = tree_graph.edge_count();
    CliqueTreeResult {
        cliques,
        tree_edges,
        total_tree_weight,
    }
}
