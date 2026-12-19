#![no_std]
extern crate alloc;

mod arena;
mod nw_simd;
mod sequence;

use core::panic::PanicInfo;
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    arena::reset_arena();

    let pairs = sequence::generate_homologous_pairs(0x4E57_5349_4D44_0001, 24);
    let mut hasher = Xxh64::new(0x9E37_79B9_7F4A_7C15);

    let mut total_cells: u64 = 0;
    let mut total_pruned: u64 = 0;

    for (idx, pair) in pairs.iter().enumerate() {
        // 1. Exact unpruned verification on first 6 pairs against scalar Needleman-Wunsch
        if idx < 6 {
            let exact = nw_simd::align_antidiagonal_simd(&pair.a, &pair.b, 512, i16::MAX);
            let scalar = sequence::scalar_nw_score(&pair.a, &pair.b);
            if exact.score != scalar {
                return 0xDEAD_0001_0000_0000
                    | ((idx as u64) << 16)
                    | ((exact.score as u16) as u64);
            }
            // Verify traceback edit counts sum to exact score
            let recon_score = (exact.matches as i32) * 5
                + (exact.indels as i32) * (sequence::GAP_PENALTY as i32);
            if recon_score < exact.score as i32 {
                return 0xDEAD_0002_0000_0000 | (idx as u64);
            }
            hasher.update(&(exact.score as i32).to_le_bytes());
        }

        // 2. Banded + X-drop pruned anti-diagonal wavefront alignment across all pairs
        let banded = nw_simd::align_antidiagonal_simd(&pair.a, &pair.b, 28, 48);
        if banded.matches == 0 || banded.cells_evaluated == 0 {
            return 0xDEAD_0003_0000_0000 | (idx as u64);
        }

        total_cells += banded.cells_evaluated as u64;
        total_pruned += banded.pruned_cells as u64;

        hasher.update(&(banded.score as i32).to_le_bytes());
        hasher.update(&banded.matches.to_le_bytes());
        hasher.update(&banded.mismatches.to_le_bytes());
        hasher.update(&banded.indels.to_le_bytes());
        hasher.update(&banded.cells_evaluated.to_le_bytes());
        hasher.update(&banded.pruned_cells.to_le_bytes());
    }

    if total_pruned == 0 || total_cells == 0 {
        return 0xDEAD_0004_0000_0000;
    }

    hasher.update(&total_cells.to_le_bytes());
    hasher.update(&total_pruned.to_le_bytes());
    hasher.digest()
}
