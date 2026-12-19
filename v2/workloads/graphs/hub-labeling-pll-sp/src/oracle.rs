use crate::bit_parallel::BitParallelPll;
use crate::graph_gen::CsrDiGraph;
use crate::pll::DirectedPllIndex;
use petgraph::graph::{NodeIndex, UnGraph};
use petgraph::visit::{Bfs, VisitMap, Visitable};
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};
use std::collections::VecDeque;
use xxhash_rust::xxh3::Xxh3;

fn bfs_exact_directed(g: &CsrDiGraph, s: usize, t: usize) -> Option<u32> {
    if s == t {
        return Some(0);
    }
    let mut dist = vec![u32::MAX; g.n];
    let mut q = VecDeque::new();
    dist[s] = 0;
    q.push_back(s);
    while let Some(u) = q.pop_front() {
        let d = dist[u];
        if u == t {
            return Some(d);
        }
        let st = g.fwd_off[u] as usize;
        let en = g.fwd_off[u + 1] as usize;
        for &v_u32 in &g.fwd_adj[st..en] {
            let v = v_u32 as usize;
            if dist[v] == u32::MAX {
                dist[v] = d + 1;
                if v == t {
                    return Some(d + 1);
                }
                q.push_back(v);
            }
        }
    }
    None
}

fn bfs_exact_undirected(ug: &UnGraph<(), ()>, adj: &[Vec<u32>], s: usize, t: usize) -> Option<u32> {
    if s == t {
        return Some(0);
    }
    // Check reachability via petgraph Bfs visitor as sanity check
    let mut bfs = Bfs::new(ug, NodeIndex::new(s));
    let mut reachable_pg = false;
    while let Some(nx) = bfs.next(ug) {
        if nx.index() == t {
            reachable_pg = true;
            break;
        }
    }
    if !reachable_pg {
        return None;
    }

    let mut dist = vec![u32::MAX; adj.len()];
    let mut q = VecDeque::new();
    dist[s] = 0;
    q.push_back(s);
    while let Some(u) = q.pop_front() {
        let d = dist[u];
        for &v_u32 in &adj[u] {
            let v = v_u32 as usize;
            if dist[v] == u32::MAX {
                dist[v] = d + 1;
                if v == t {
                    return Some(d + 1);
                }
                q.push_back(v);
            }
        }
    }
    let _ = ug.visit_map().is_visited(&NodeIndex::<u32>::new(s));
    None
}

pub fn verify_and_hash_directed(
    hasher: &mut Xxh3,
    g: &CsrDiGraph,
    pll: &DirectedPllIndex,
    seed: u64,
    num_queries: usize,
) -> bool {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let (tot_entries, avg_x100, max_comb) = pll.simd_label_stats();
    hasher.update(&tot_entries.to_le_bytes());
    hasher.update(&avg_x100.to_le_bytes());
    hasher.update(&max_comb.to_le_bytes());
    hasher.update(&pll.pruned_fwd.to_le_bytes());
    hasher.update(&pll.pruned_bwd.to_le_bytes());

    let mut reachable_cnt = 0u32;
    let mut dist_sum = 0u64;

    for q in 0..num_queries {
        let s = (rng.next_u32() as usize) % g.n;
        let t = if q % 19 == 0 {
            s
        } else {
            (rng.next_u32() as usize) % g.n
        };
        let ans = pll.query(s, t);
        let truth = bfs_exact_directed(g, s, t);
        if ans != truth {
            return false;
        }
        let encoded = ans.unwrap_or(u32::MAX);
        hasher.update(&encoded.to_le_bytes());
        if let Some(d) = ans {
            reachable_cnt += 1;
            dist_sum += d as u64;
        }
    }
    hasher.update(&reachable_cnt.to_le_bytes());
    hasher.update(&dist_sum.to_le_bytes());
    true
}

pub fn verify_and_hash_undirected_bp(
    hasher: &mut Xxh3,
    ug: &UnGraph<(), ()>,
    adj: &[Vec<u32>],
    bp_pll: &BitParallelPll,
    seed: u64,
    num_queries: usize,
) -> bool {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let tot_labels: u64 = bp_pll.labels.iter().map(|v| v.len() as u64).sum();
    hasher.update(&tot_labels.to_le_bytes());

    for _ in 0..num_queries {
        let s = (rng.next_u32() as usize) % bp_pll.n;
        let t = (rng.next_u32() as usize) % bp_pll.n;
        let ans = bp_pll.query(s, t);
        let truth = bfs_exact_undirected(ug, adj, s, t);
        if ans != truth {
            return false;
        }
        hasher.update(&ans.unwrap_or(u32::MAX).to_le_bytes());
    }
    true
}
