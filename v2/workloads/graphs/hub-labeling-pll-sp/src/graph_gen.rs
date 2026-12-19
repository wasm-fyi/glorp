use petgraph::graph::{DiGraph, NodeIndex, UnGraph};
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

pub struct CsrDiGraph {
    pub n: usize,
    pub fwd_off: Vec<u32>,
    pub fwd_adj: Vec<u32>,
    pub bwd_off: Vec<u32>,
    pub bwd_adj: Vec<u32>,
}

impl CsrDiGraph {
    pub fn from_petgraph(g: DiGraph<(), ()>) -> Self {
        let n = g.node_count();
        let mut fwd_deg = vec![0u32; n];
        let mut bwd_deg = vec![0u32; n];
        for e in g.raw_edges() {
            let u = e.source().index();
            let v = e.target().index();
            if u != v {
                fwd_deg[u] += 1;
                bwd_deg[v] += 1;
            }
        }
        let mut fwd_off = vec![0u32; n + 1];
        let mut bwd_off = vec![0u32; n + 1];
        for i in 0..n {
            fwd_off[i + 1] = fwd_off[i] + fwd_deg[i];
            bwd_off[i + 1] = bwd_off[i] + bwd_deg[i];
        }
        let mut fwd_adj = vec![0u32; fwd_off[n] as usize];
        let mut bwd_adj = vec![0u32; bwd_off[n] as usize];
        let mut fcur = fwd_off.clone();
        let mut bcur = bwd_off.clone();

        for e in g.raw_edges() {
            let u = e.source().index();
            let v = e.target().index();
            if u == v {
                continue;
            }
            fwd_adj[fcur[u] as usize] = v as u32;
            fcur[u] += 1;
            bwd_adj[bcur[v] as usize] = u as u32;
            bcur[v] += 1;
        }

        // Sort & deduplicate adjacency lists for deterministic traversal
        for u in 0..n {
            let s = fwd_off[u] as usize;
            let e = fwd_off[u + 1] as usize;
            fwd_adj[s..e].sort_unstable();
            let s2 = bwd_off[u] as usize;
            let e2 = bwd_off[u + 1] as usize;
            bwd_adj[s2..e2].sort_unstable();
        }

        Self {
            n,
            fwd_off,
            fwd_adj,
            bwd_off,
            bwd_adj,
        }
    }
}

/// Directed road-like grid with one-way arterials and expressway shortcuts.
pub fn gen_directed_road_grid(rows: usize, cols: usize, seed: u64) -> CsrDiGraph {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let n = rows * cols;
    let mut g = DiGraph::<(), ()>::with_capacity(n, n * 4);
    for _ in 0..n {
        g.add_node(());
    }
    for r in 0..rows {
        for c in 0..cols {
            let u = NodeIndex::new(r * cols + c);
            if c + 1 < cols {
                let v = NodeIndex::new(r * cols + (c + 1));
                if r % 2 == 0 {
                    g.add_edge(u, v, ());
                    if (rng.next_u32() & 3) == 0 {
                        g.add_edge(v, u, ());
                    }
                } else {
                    g.add_edge(v, u, ());
                    if (rng.next_u32() & 3) == 0 {
                        g.add_edge(u, v, ());
                    }
                }
            }
            if r + 1 < rows {
                let v = NodeIndex::new((r + 1) * cols + c);
                if c % 2 == 0 {
                    g.add_edge(u, v, ());
                    if (rng.next_u32() % 5) == 0 {
                        g.add_edge(v, u, ());
                    }
                } else {
                    g.add_edge(v, u, ());
                    if (rng.next_u32() % 5) == 0 {
                        g.add_edge(u, v, ());
                    }
                }
            }
            // Express shortcuts
            if (rng.next_u32() % 23) == 0 {
                let t = (rng.next_u32() as usize) % n;
                if t != u.index() {
                    g.add_edge(u, NodeIndex::new(t), ());
                }
            }
        }
    }
    CsrDiGraph::from_petgraph(g)
}

/// Directed scale-free preferential-attachment web/social graph.
pub fn gen_directed_scale_free(n: usize, seed: u64) -> CsrDiGraph {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut g = DiGraph::<(), ()>::with_capacity(n, n * 4);
    for _ in 0..n {
        g.add_node(());
    }
    let mut pool = Vec::with_capacity(n * 8);
    let m0 = 6.min(n);
    for i in 0..m0 {
        for j in 0..m0 {
            if i != j && ((i + j) % 2 == 0 || i + 1 == j) {
                g.add_edge(NodeIndex::new(i), NodeIndex::new(j), ());
                pool.push(i);
                pool.push(j);
            }
        }
    }
    for u in m0..n {
        let mut added = 0;
        let mut tries = 0;
        while added < 3 && tries < 24 {
            tries += 1;
            let v = pool[(rng.next_u32() as usize) % pool.len()];
            if v != u {
                if (rng.next_u32() & 1) == 0 {
                    g.add_edge(NodeIndex::new(u), NodeIndex::new(v), ());
                } else {
                    g.add_edge(NodeIndex::new(v), NodeIndex::new(u), ());
                }
                if (rng.next_u32() % 5) == 0 {
                    g.add_edge(NodeIndex::new(v), NodeIndex::new(u), ());
                }
                pool.push(u);
                pool.push(v);
                added += 1;
            }
        }
    }
    CsrDiGraph::from_petgraph(g)
}

/// Undirected small-world + hub graph wrapped with petgraph UnGraph.
pub fn gen_undirected_social(n: usize, seed: u64) -> (Vec<Vec<u32>>, UnGraph<(), ()>) {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut ug = UnGraph::<(), ()>::with_capacity(n, n * 4);
    for _ in 0..n {
        ug.add_node(());
    }
    let mut adj = vec![Vec::new(); n];
    let mut pool = Vec::with_capacity(n * 8);

    // Ring backbone + preferential shortcuts
    for i in 0..n {
        let j = (i + 1) % n;
        adj[i].push(j as u32);
        adj[j].push(i as u32);
        ug.add_edge(NodeIndex::new(i), NodeIndex::new(j), ());
        pool.push(i);
        pool.push(j);
    }

    for u in 0..n {
        for _ in 0..2 {
            let v = pool[(rng.next_u32() as usize) % pool.len()];
            if v != u && !adj[u].contains(&(v as u32)) {
                adj[u].push(v as u32);
                adj[v].push(u as u32);
                ug.add_edge(NodeIndex::new(u), NodeIndex::new(v), ());
                pool.push(u);
                pool.push(v);
            }
        }
    }
    for list in &mut adj {
        list.sort_unstable();
    }
    (adj, ug)
}
