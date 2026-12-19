mod kcore;
mod ktruss;

use kcore::{batagelj_zaversnik_kcore, gen_ba_with_planted_core, gen_onion_shells};
use ktruss::ktruss_decompose;
use xxhash_rust::xxh3::Xxh3;

fn run_graph_analysis(hasher: &mut Xxh3, adj: &[Vec<u32>]) -> bool {
    let kc = match batagelj_zaversnik_kcore(adj) {
        Some(r) => r,
        None => return false,
    };
    let kt = match ktruss_decompose(adj) {
        Some(r) => r,
        None => return false,
    };

    hasher.update(&kc.degeneracy.to_le_bytes());
    hasher.update(&kc.simd_core_sum.to_le_bytes());
    for &c in &kc.core {
        hasher.update(&c.to_le_bytes());
    }

    hasher.update(&kt.max_truss.to_le_bytes());
    hasher.update(&(kt.max_truss_edges as u32).to_le_bytes());
    hasher.update(&(kt.max_truss_vertices as u32).to_le_bytes());
    for &t in &kt.edge_truss {
        hasher.update(&t.to_le_bytes());
    }
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut hasher = Xxh3::new();

    // 1. Barabasi-Albert scale-free graph with planted K_12 core (N = 512)
    let g1 = gen_ba_with_planted_core(512, 12, 0xC08E_0001);
    if !run_graph_analysis(&mut hasher, &g1) {
        return 0xDEAD_0001;
    }

    // 2. Multi-shell nested onion graph (N = 400)
    let g2 = gen_onion_shells(0xC08E_0002);
    if !run_graph_analysis(&mut hasher, &g2) {
        return 0xDEAD_0002;
    }

    hasher.digest()
}
