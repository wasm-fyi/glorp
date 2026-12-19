use alloc::vec::Vec;
use petgraph::graph::{DiGraph, NodeIndex};

use crate::mcf::{Commodity, EdgeAttr, McfProblem};

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn add_bidir(g: &mut DiGraph<(), EdgeAttr>, u: usize, v: usize, cap_uv: f64, cap_vu: f64) {
    g.add_edge(
        NodeIndex::new(u),
        NodeIndex::new(v),
        EdgeAttr {
            cap: cap_uv,
            length: 0.0,
            total_flow: 0.0,
        },
    );
    g.add_edge(
        NodeIndex::new(v),
        NodeIndex::new(u),
        EdgeAttr {
            cap: cap_vu,
            length: 0.0,
            total_flow: 0.0,
        },
    );
}

/// Directed torus-grid + express chord backbone network with multi-commodity demands.
pub fn build_grid_backbone(rows: usize, cols: usize, k_count: usize, seed: u64) -> McfProblem {
    let mut rng = seed;
    let n = rows * cols;
    let mut g = DiGraph::with_capacity(n, n * 5);
    for _ in 0..n {
        g.add_node(());
    }

    for r in 0..rows {
        for c in 0..cols {
            let u = r * cols + c;
            let right = r * cols + ((c + 1) % cols);
            let down = ((r + 1) % rows) * cols + c;
            let cap_h = 8.0 + (splitmix64(&mut rng) % 12) as f64;
            let cap_v = 8.0 + (splitmix64(&mut rng) % 12) as f64;
            add_bidir(&mut g, u, right, cap_h, cap_h * 0.9);
            add_bidir(&mut g, u, down, cap_v, cap_v * 0.9);
            if ((r + c) & 1) == 0 {
                let diag = ((r + 1) % rows) * cols + ((c + 1) % cols);
                let cap_d = 6.0 + (splitmix64(&mut rng) % 10) as f64;
                add_bidir(&mut g, u, diag, cap_d, cap_d);
            }
        }
    }

    let mut commodities = Vec::with_capacity(k_count);
    for i in 0..k_count {
        let src = (splitmix64(&mut rng) as usize) % n;
        let mut dst = (splitmix64(&mut rng) as usize) % n;
        if dst == src {
            dst = (src + n / 2 + 1) % n;
        }
        let demand = 2.0 + ((i % 4) as f64) * 1.25;
        commodities.push(Commodity { src, dst, demand });
    }

    McfProblem {
        graph: g,
        commodities,
    }
}

/// Layered WAN core with regional bottleneck links and cross-continental demands.
pub fn build_layered_wan(layers: usize, width: usize, k_count: usize, seed: u64) -> McfProblem {
    let mut rng = seed;
    let n = layers * width;
    let mut g = DiGraph::with_capacity(n, n * 4);
    for _ in 0..n {
        g.add_node(());
    }

    for l in 0..layers {
        for w in 0..width {
            let u = l * width + w;
            let next_w = l * width + ((w + 1) % width);
            let ring_cap = 10.0 + (splitmix64(&mut rng) % 9) as f64;
            add_bidir(&mut g, u, next_w, ring_cap, ring_cap);

            if l + 1 < layers {
                for off in 0..2usize {
                    let v = (l + 1) * width + ((w + off) % width);
                    let link_cap = 7.0 + (splitmix64(&mut rng) % 14) as f64;
                    add_bidir(&mut g, u, v, link_cap, link_cap * 0.85);
                }
            }
        }
    }

    let mut commodities = Vec::with_capacity(k_count);
    for i in 0..k_count {
        let src = i % width;
        let dst = (layers - 1) * width + ((i * 3 + 1) % width);
        let demand = 3.0 + ((splitmix64(&mut rng) % 4) as f64);
        commodities.push(Commodity { src, dst, demand });
    }

    McfProblem {
        graph: g,
        commodities,
    }
}
