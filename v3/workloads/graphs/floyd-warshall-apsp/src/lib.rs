mod blocked_fw;
mod corpus;

use crate::blocked_fw::{audit_apsp, ApspMatrix};
use petgraph::graph::DiGraph;
use xxhash_rust::xxh64::xxh64;

fn mix64(h: u64, v: u64) -> u64 {
    let x = (h ^ v.wrapping_add(0x9e3779b97f4a7c15)).wrapping_mul(0xbf58476d1ce4e5b9);
    x ^ (x >> 31)
}

fn run_apsp_case(g: &DiGraph<(), i32>, cross_check: bool, seed: u64) -> u64 {
    let mut apsp = ApspMatrix::from_petgraph(g);
    apsp.solve_blocked();
    let (reach_pairs, route_digest) = audit_apsp(g, &apsp, cross_check);

    let mut raw = Vec::with_capacity(apsp.n * apsp.n * 4);
    for i in 0..apsp.n {
        let row = i * apsp.n_pad;
        for j in 0..apsp.n {
            raw.extend_from_slice(&apsp.dist[row + j].to_le_bytes());
        }
    }
    let mat_hash = xxh64(&raw, seed);

    let mut h = mix64(seed, mat_hash);
    h = mix64(h, reach_pairs);
    h = mix64(h, route_digest);
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;

    // 1. Cross-verified against petgraph::algo::floyd_warshall + naive FW (96 nodes -> 2x2 tiles)
    let g1 = corpus::build_transit_hub_digraph(96, 5, 0x1111_2222_3333_4444);
    h = mix64(h, run_apsp_case(&g1, true, 0xa1a1_b2b2_c3c3_d4d4));

    // 2. Multi-cluster 192-node digraph (3x3 = 9 tiles of 64x64)
    let g2 = corpus::build_clustered_mesh_digraph(8, 24, 0x5555_6666_7777_8888);
    h = mix64(h, run_apsp_case(&g2, false, 0xe5e5_f6f6_0707_1818));

    // 3. Large 256-node hub digraph (4x4 = 16 tiles of 64x64)
    let g3 = corpus::build_transit_hub_digraph(256, 6, 0x9999_aaaa_bbbb_cccc);
    h = mix64(h, run_apsp_case(&g3, false, 0x2929_3a3a_4b4b_5c5c));

    h
}
