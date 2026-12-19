use crate::c1p::recognize_interval_from_cliques;
use crate::clique_tree::build_clique_tree;
use crate::lex_bfs::check_chordal;
use petgraph::graph::{NodeIndex, UnGraph};
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};
use xxhash_rust::xxh3::Xxh3;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ExpectedClass {
    Interval,
    ChordalNonInterval,
    NonChordal,
}

fn add_undirected(adj: &mut [Vec<usize>], ug: &mut UnGraph<(), ()>, u: usize, v: usize) {
    if u != v && !adj[u].contains(&v) {
        adj[u].push(v);
        adj[v].push(u);
        ug.add_edge(NodeIndex::new(u), NodeIndex::new(v), ());
    }
}

/// Generate a guaranteed interval graph from random 1D closed intervals [l, r].
pub fn gen_interval_graph(n: usize, max_coord: usize, seed: u64) -> Vec<Vec<usize>> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut segs = Vec::with_capacity(n);
    for _ in 0..n {
        let a = (rng.next_u32() as usize) % max_coord;
        let len = 1 + ((rng.next_u32() as usize) % (max_coord / 4).max(4));
        segs.push((a, a + len));
    }

    let mut adj = vec![Vec::new(); n];
    let mut ug = UnGraph::<(), ()>::with_capacity(n, n * 8);
    for _ in 0..n {
        ug.add_node(());
    }
    for i in 0..n {
        for j in (i + 1)..n {
            if segs[i].0.max(segs[j].0) <= segs[i].1.min(segs[j].1) {
                add_undirected(&mut adj, &mut ug, i, j);
            }
        }
    }
    for list in &mut adj {
        list.sort_unstable();
    }
    adj
}

/// Generate a chordal non-interval graph: an asteroidal-triple tree (subdivided K_{1,3}
/// attached to random chordal cliques / interval wings!).
pub fn gen_chordal_non_interval(wings: usize, wing_sz: usize, seed: u64) -> Vec<Vec<usize>> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    // Center vertex 0 + 3 branching arms of length 2 (subdivided claw S_3 = AT)
    // plus chordal k-trees attached to each arm tip!
    let base = 7;
    let n = base + wings * wing_sz;
    let mut adj = vec![Vec::new(); n];
    let mut ug = UnGraph::<(), ()>::with_capacity(n, n * 4);
    for _ in 0..n {
        ug.add_node(());
    }
    // 0 -> 1 -> 2, 0 -> 3 -> 4, 0 -> 5 -> 6 (vertices 2, 4, 6 form an Asteroidal Triple!)
    add_undirected(&mut adj, &mut ug, 0, 1);
    add_undirected(&mut adj, &mut ug, 1, 2);
    add_undirected(&mut adj, &mut ug, 0, 3);
    add_undirected(&mut adj, &mut ug, 3, 4);
    add_undirected(&mut adj, &mut ug, 0, 5);
    add_undirected(&mut adj, &mut ug, 5, 6);

    let anchors = [2usize, 4, 6];
    let mut cur = base;
    for w in 0..wings {
        let anchor = anchors[w % 3];
        // Build a chordal 2-tree wing rooted at anchor
        let mut prev_pair = (anchor, cur);
        add_undirected(&mut adj, &mut ug, anchor, cur);
        for offset in 1..wing_sz {
            let v = cur + offset;
            add_undirected(&mut adj, &mut ug, prev_pair.0, v);
            add_undirected(&mut adj, &mut ug, prev_pair.1, v);
            if (rng.next_u32() & 1) == 0 {
                prev_pair = (prev_pair.1, v);
            } else {
                prev_pair = (prev_pair.0, v);
            }
        }
        cur += wing_sz;
    }
    for list in &mut adj {
        list.sort_unstable();
    }
    adj
}

/// Generate a non-chordal graph containing an induced hole C_k (k >= 4).
pub fn gen_non_chordal_hole(n: usize, hole_len: usize, seed: u64) -> Vec<Vec<usize>> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut adj = vec![Vec::new(); n];
    let mut ug = UnGraph::<(), ()>::with_capacity(n, n * 4);
    for _ in 0..n {
        ug.add_node(());
    }
    // Chordless cycle on 0..hole_len
    for i in 0..hole_len {
        add_undirected(&mut adj, &mut ug, i, (i + 1) % hole_len);
    }
    // Chordal tail attached to vertex 0
    for u in hole_len..n {
        let target = if u == hole_len {
            0
        } else {
            hole_len + ((rng.next_u32() as usize) % (u - hole_len))
        };
        add_undirected(&mut adj, &mut ug, u, target);
    }
    for list in &mut adj {
        list.sort_unstable();
    }
    adj
}

pub fn run_and_verify_case(
    hasher: &mut Xxh3,
    adj: &[Vec<usize>],
    expected: ExpectedClass,
) -> bool {
    let n = adj.len();
    let peo = check_chordal(adj);

    match expected {
        ExpectedClass::NonChordal => {
            if peo.is_chordal {
                return false;
            }
            hasher.update(&[0u8]);
            hasher.update(&(n as u32).to_le_bytes());
            true
        }
        ExpectedClass::ChordalNonInterval => {
            if !peo.is_chordal {
                return false;
            }
            let ct = build_clique_tree(n, &peo);
            let rec = recognize_interval_from_cliques(n, adj, &ct.cliques);
            if rec.is_interval {
                return false;
            }
            hasher.update(&[1u8]);
            hasher.update(&(ct.cliques.len() as u32).to_le_bytes());
            hasher.update(&(ct.tree_edges.len() as u32).to_le_bytes());
            hasher.update(&(ct.total_tree_weight as u32).to_le_bytes());
            hasher.update(&(rec.clique_order.len() as u32).to_le_bytes());
            true
        }
        ExpectedClass::Interval => {
            if !peo.is_chordal {
                return false;
            }
            let ct = build_clique_tree(n, &peo);
            let rec = recognize_interval_from_cliques(n, adj, &ct.cliques);
            if !rec.is_interval {
                return false;
            }
            hasher.update(&[2u8]);
            hasher.update(&(ct.cliques.len() as u32).to_le_bytes());
            hasher.update(&(ct.tree_edges.len() as u32).to_le_bytes());
            hasher.update(&(ct.total_tree_weight as u32).to_le_bytes());
            hasher.update(&(rec.clique_order.len() as u32).to_le_bytes());
            for &(l, r) in &rec.intervals {
                hasher.update(&(l as u32).to_le_bytes());
                hasher.update(&(r as u32).to_le_bytes());
            }
            true
        }
    }
}
