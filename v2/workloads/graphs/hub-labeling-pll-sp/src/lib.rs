mod bit_parallel;
mod graph_gen;
mod oracle;
mod pll;

use bit_parallel::BitParallelPll;
use graph_gen::{gen_directed_road_grid, gen_directed_scale_free, gen_undirected_social};
use oracle::{verify_and_hash_directed, verify_and_hash_undirected_bp};
use pll::DirectedPllIndex;
use xxhash_rust::xxh3::Xxh3;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut hasher = Xxh3::new();

    // 1. Directed road-arterial 24x24 grid (576 vertices) with express shortcuts
    let g1 = gen_directed_road_grid(24, 24, 0x911_0001);
    let pll1 = DirectedPllIndex::build(&g1);
    if !verify_and_hash_directed(&mut hasher, &g1, &pll1, 0xA11_0001, 200) {
        return 0xDEAD_0001;
    }

    // 2. Directed scale-free preferential-attachment graph (640 vertices)
    let g2 = gen_directed_scale_free(640, 0x911_0002);
    let pll2 = DirectedPllIndex::build(&g2);
    if !verify_and_hash_directed(&mut hasher, &g2, &pll2, 0xA11_0002, 200) {
        return 0xDEAD_0002;
    }

    // 3. Undirected small-world social graph (512 vertices) with AIY Bit-Parallel PLL
    let (adj3, ug3) = gen_undirected_social(512, 0x911_0003);
    let bp_pll3 = BitParallelPll::build(&adj3);
    if !verify_and_hash_undirected_bp(&mut hasher, &ug3, &adj3, &bp_pll3, 0xA11_0003, 200) {
        return 0xDEAD_0003;
    }

    hasher.digest()
}
