// Exact Matching Validator & Edmonds Blossom Optimality Verifier.
//
// 1. Verifies structural validity of a matching (every matched edge exists in
//    the graph, mate[mate[u]] == u, no self-loops).
// 2. Runs a complete Edmonds Blossom augmenting-path search from all remaining
//    free vertices to prove mathematically that ZERO augmenting paths remain
//    (i.e. the matching cardinality is 100% globally optimal!).

use crate::graph::CsrGraph;
use std::collections::VecDeque;

pub fn verify_matching_optimal(g: &CsrGraph, mate: &[i32]) -> usize {
    let n = g.n;
    assert_eq!(mate.len(), n);

    let mut matched_edges = 0usize;
    for u in 0..n {
        let m = mate[u];
        if m == -1 {
            continue;
        }
        let v = m as usize;
        assert!(v < n && v != u, "invalid mate index");
        assert_eq!(mate[v], u as i32, "asymmetric mate");
        let (nbs, _) = g.adj(u);
        assert!(nbs.contains(&v), "matched pair is not a graph edge");
        if u < v {
            matched_edges += 1;
        }
    }

    // Prove optimality via Edmonds Blossom search: no free vertex can reach
    // another free vertex via an alternating path!
    if has_any_augmenting_path(g, mate) {
        panic!("matching is NOT maximum: an augmenting path still exists!");
    }

    matched_edges
}

/// Complete Edmonds Blossom augmenting-path existence check.
/// Returns true iff an augmenting path exists in `(g, mate)`.
pub fn has_any_augmenting_path(g: &CsrGraph, mate: &[i32]) -> bool {
    let n = g.n;
    let mut base: Vec<usize> = vec![0; n];
    let mut p: Vec<i32> = vec![-1; n];
    let mut used: Vec<bool> = vec![false; n];
    let mut blossom: Vec<bool> = vec![false; n];
    let mut lca_mark: Vec<u32> = vec![0; n];
    let mut lca_gen: u32 = 0;
    let mut q: VecDeque<usize> = VecDeque::with_capacity(n);

    for root in 0..n {
        if mate[root] != -1 {
            continue;
        }
        used.fill(false);
        p.fill(-1);
        for i in 0..n {
            base[i] = i;
        }
        q.clear();
        used[root] = true;
        q.push_back(root);

        while let Some(v) = q.pop_front() {
            let (nbs, _) = g.adj(v);
            for &to in nbs {
                if base[v] == base[to] || mate[v] == to as i32 {
                    continue;
                }
                if to == root || (mate[to] != -1 && p[mate[to] as usize] != -1) {
                    // Find LCA in alternating tree
                    lca_gen = lca_gen.wrapping_add(1);
                    let mut a = v;
                    loop {
                        a = base[a];
                        lca_mark[a] = lca_gen;
                        if mate[a] == -1 {
                            break;
                        }
                        a = p[mate[a] as usize] as usize;
                    }
                    let mut b = to;
                    let cur_base = loop {
                        b = base[b];
                        if lca_mark[b] == lca_gen {
                            break b;
                        }
                        b = p[mate[b] as usize] as usize;
                    };

                    blossom.fill(false);
                    mark_path(v, cur_base, to as i32, &base, mate, &mut p, &mut blossom);
                    mark_path(to, cur_base, v as i32, &base, mate, &mut p, &mut blossom);
                    for i in 0..n {
                        if blossom[base[i]] {
                            base[i] = cur_base;
                            if !used[i] {
                                used[i] = true;
                                q.push_back(i);
                            }
                        }
                    }
                } else if p[to] == -1 {
                    p[to] = v as i32;
                    if mate[to] == -1 {
                        return true;
                    }
                    let mt = mate[to] as usize;
                    used[mt] = true;
                    q.push_back(mt);
                }
            }
        }
    }
    false
}

fn mark_path(
    mut v: usize,
    b: usize,
    mut children: i32,
    base: &[usize],
    mate: &[i32],
    p: &mut [i32],
    blossom: &mut [bool],
) {
    while base[v] != b {
        let mv = mate[v] as usize;
        blossom[base[v]] = true;
        blossom[base[mv]] = true;
        p[v] = children;
        children = mv as i32;
        v = p[mv] as usize;
    }
}
