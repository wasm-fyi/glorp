mod c1p;
mod clique_tree;
mod lex_bfs;
mod suite;

use suite::{
    gen_chordal_non_interval, gen_interval_graph, gen_non_chordal_hole, run_and_verify_case,
    ExpectedClass,
};
use xxhash_rust::xxh3::Xxh3;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut hasher = Xxh3::new();

    // 1. Dense random interval graph (N = 220)
    let g1 = gen_interval_graph(220, 120, 0x17E8_0001);
    if !run_and_verify_case(&mut hasher, &g1, ExpectedClass::Interval) {
        return 0xDEAD_0001;
    }

    // 2. Sparse multi-component interval graph (N = 260)
    let g2 = gen_interval_graph(260, 400, 0x17E8_0002);
    if !run_and_verify_case(&mut hasher, &g2, ExpectedClass::Interval) {
        return 0xDEAD_0002;
    }

    // 3. Chordal non-interval graph with asteroidal triple & 2-tree wings (N = 187)
    let g3 = gen_chordal_non_interval(6, 30, 0x17E8_0003);
    if !run_and_verify_case(&mut hasher, &g3, ExpectedClass::ChordalNonInterval) {
        return 0xDEAD_0003;
    }

    // 4. Non-chordal graph with induced 6-hole (N = 160)
    let g4 = gen_non_chordal_hole(160, 6, 0x17E8_0004);
    if !run_and_verify_case(&mut hasher, &g4, ExpectedClass::NonChordal) {
        return 0xDEAD_0004;
    }

    // 5. Large interval graph (N = 320)
    let g5 = gen_interval_graph(320, 220, 0x17E8_0005);
    if !run_and_verify_case(&mut hasher, &g5, ExpectedClass::Interval) {
        return 0xDEAD_0005;
    }

    hasher.digest()
}
