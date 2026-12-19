#![no_std]

extern crate alloc;

mod alloc_bump;
mod csr;
mod hits;

use core::panic::PanicInfo;
use libm::fabs;
use xxhash_rust::xxh64::xxh64;

use crate::alloc_bump::reset_heap;
use crate::csr::{build_citation_graph, build_topical_web_graph};
use crate::hits::solve_hits;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn hash_u64(acc: u64, val: u64) -> u64 {
    let bytes = val.to_le_bytes();
    xxh64(&bytes, acc)
}

#[inline]
fn quantize_f64(v: f64) -> u64 {
    // Quantize to 1e-9 units for cross-engine deterministic bit representation
    let scaled = (v * 1_000_000_000.0 + 0.5) as u64;
    scaled
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut digest = 0x517c_c1b7_2722_0a95u64;

    // Graph 1: 256-node layered citation graph
    let g1 = build_citation_graph(256, 0x1A2B_3C4D_5E6F_7081);
    let r1 = solve_hits(&g1, 600, 1e-11);
    if r1.eigen_residual > 1e-6 || fabs(r1.sigma_auth - r1.sigma_hub) > 1e-6 {
        return 0xDEAD_0001;
    }

    // Graph 2: 320-node 4-topic bipartite web core graph
    let g2 = build_topical_web_graph(320, 4, 0xCAFE_BABE_1337_4242);
    let r2 = solve_hits(&g2, 600, 1e-11);
    if r2.eigen_residual > 1e-6 || fabs(r2.sigma_auth - r2.sigma_hub) > 1e-6 {
        return 0xDEAD_0002;
    }

    // Graph 3: 384-node dense citation graph with another seed
    let g3 = build_citation_graph(384, 0x9E37_79B9_7F4A_7C15);
    let r3 = solve_hits(&g3, 600, 1e-11);
    if r3.eigen_residual > 1e-6 {
        return 0xDEAD_0003;
    }

    for res in [&r1, &r2, &r3] {
        digest = hash_u64(digest, res.iters as u64);
        digest = hash_u64(digest, quantize_f64(res.sigma_auth));
        digest = hash_u64(digest, quantize_f64(res.sigma_hub));
        for &id in &res.top_hubs {
            digest = hash_u64(digest, id as u64);
            digest = hash_u64(digest, quantize_f64(res.hub[id as usize]));
        }
        for &id in &res.top_auths {
            digest = hash_u64(digest, id as u64);
            digest = hash_u64(digest, quantize_f64(res.auth[id as usize]));
        }
        for i in (0..res.hub.len()).step_by(8) {
            digest = hash_u64(digest, quantize_f64(res.hub[i]));
            digest = hash_u64(digest, quantize_f64(res.auth[i]));
        }
    }

    digest
}
