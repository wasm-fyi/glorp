// Micali-Vazirani Phase-Synchronized General Graph Maximum Matching Benchmark
//
// Builds a diverse corpus of non-bipartite general graphs using `petgraph`,
// solves each to exact maximum cardinality using our phase-synchronized MV
// engine (`even/odd` BFS DAG + tenacity bridges + Red/Blue DDFS + blossom petals),
// verifies global optimality via an independent Edmonds Blossom oracle, and
// folds matching results & Wasm 3.0 relaxed-simd digests via `xxhash-rust`.

mod ddfs;
mod graph;
mod mv;
mod scenarios;
mod simd_ops;
mod verify_matching;

use crate::mv::MvSolver;
use crate::simd_ops::summarize_matching_simd;
use crate::verify_matching::verify_matching_optimal;
use xxhash_rust::xxh64::xxh64;

fn mix64(h: u64, v: u64) -> u64 {
    let x = (h ^ v.wrapping_add(0x9e3779b97f4a7c15)).wrapping_mul(0xbf58476d1ce4e5b9);
    x ^ (x >> 31)
}

fn solve_and_hash(g: &graph::CsrGraph, seed: u64) -> u64 {
    let mut solver = MvSolver::new(g);
    let stats = solver.solve();

    // Prove exact maximum cardinality matching!
    let verified_size = verify_matching_optimal(g, &solver.mate);
    assert_eq!(verified_size, stats.matching_size);

    let (unmatched, simd_digest) = summarize_matching_simd(&solver.mate, &g.degrees);
    assert_eq!(unmatched + 2 * verified_size, g.n);

    // Hash canonical byte representation of mate[] using xxHash64
    let mut bytes = Vec::with_capacity(g.n * 4);
    for &m in &solver.mate {
        bytes.extend_from_slice(&m.to_le_bytes());
    }
    let mate_hash = xxh64(&bytes, seed);

    let mut h = mix64(seed, mate_hash);
    h = mix64(h, simd_digest);
    h = mix64(h, verified_size as u64);
    h = mix64(h, stats.phases as u64);
    h = mix64(h, stats.blossoms_formed as u64);
    h = mix64(h, stats.bridges_processed as u64);
    h = mix64(h, stats.vertices_erased as u64);
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;

    let g1 = scenarios::build_nested_blossom_tower();
    h = mix64(h, solve_and_hash(&g1, 0x1111_2222_3333_4444));

    let g2 = scenarios::build_generalized_petersen_cluster();
    h = mix64(h, solve_and_hash(&g2, 0x5555_6666_7777_8888));

    let g3 = scenarios::build_sparse_erdos_renyi(360, 620, 0x9999_aaaa_bbbb_cccc);
    h = mix64(h, solve_and_hash(&g3, 0x9999_aaaa_bbbb_cccc));

    let g4 = scenarios::build_sparse_erdos_renyi(540, 1180, 0xdddd_eeee_ffff_0001);
    h = mix64(h, solve_and_hash(&g4, 0xdddd_eeee_ffff_0001));

    let g5 = scenarios::build_triangular_defect_mesh();
    h = mix64(h, solve_and_hash(&g5, 0x1357_2468_ace0_bdf1));

    let g6 = scenarios::build_scale_free_general(768, 0xfeed_face_dead_beef);
    h = mix64(h, solve_and_hash(&g6, 0xfeed_face_dead_beef));

    h
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn inspect_mv_stats() {
        let cases = [
            ("nested_blossom_tower", scenarios::build_nested_blossom_tower()),
            ("generalized_petersen", scenarios::build_generalized_petersen_cluster()),
            ("sparse_er_360", scenarios::build_sparse_erdos_renyi(360, 620, 0x9999_aaaa_bbbb_cccc)),
            ("sparse_er_540", scenarios::build_sparse_erdos_renyi(540, 1180, 0xdddd_eeee_ffff_0001)),
            ("triangular_defect_mesh", scenarios::build_triangular_defect_mesh()),
            ("scale_free_768", scenarios::build_scale_free_general(768, 0xfeed_face_dead_beef)),
        ];
        for (name, g) in &cases {
            let mut solver = MvSolver::new(g);
            let s = solver.solve();
            let v = verify_matching_optimal(g, &solver.mate);
            println!(
                "{name:24} n={:4} m={:4} match={:3} phases={:2} aug={:3} blossoms={:3} bridges={:4} erased={:4}",
                g.n, g.m, v, s.phases, s.paths_augmented, s.blossoms_formed, s.bridges_processed, s.vertices_erased
            );
        }
    }
}
