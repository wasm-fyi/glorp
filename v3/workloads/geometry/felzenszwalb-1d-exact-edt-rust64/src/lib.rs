#![no_std]

extern crate alloc;

mod alloc_bump;
mod edt;
mod scenes;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::edt::{edt_2d_exact, EdtScratch};
use crate::scenes::build_all_scenes;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut all_scenes = build_all_scenes();
    let max_dim = all_scenes
        .iter()
        .map(|s| s.width.max(s.height))
        .max()
        .unwrap_or(1);
    let mut scratch = EdtScratch::new(max_dim);

    let mut digest_buf: Vec<u8> = Vec::with_capacity(64 * 1024);

    for scene in &mut all_scenes {
        let summary = edt_2d_exact(
            scene.width,
            scene.height,
            &mut scene.grid,
            &mut scene.sites,
            &mut scratch,
            scene.verify_voronoi,
        );

        digest_buf.extend_from_slice(&(scene.width as u32).to_le_bytes());
        digest_buf.extend_from_slice(&(scene.height as u32).to_le_bytes());
        digest_buf.extend_from_slice(&summary.total_parabolas_kept.to_le_bytes());
        digest_buf.extend_from_slice(&summary.max_sq_dist.to_le_bytes());
        digest_buf.extend_from_slice(&summary.sum_sq_dist.to_le_bytes());
        digest_buf.extend_from_slice(&summary.verified_cells.to_le_bytes());
        digest_buf.extend_from_slice(&summary.violation_count.to_le_bytes());

        // Quantize distances deterministically (exact integers for binary scenes, 1/1024ths for sampled)
        for &d in &scene.grid {
            let q = if scene.verify_voronoi {
                (d + 0.5) as u64
            } else {
                (d * 1024.0 + 0.5) as u64
            };
            digest_buf.extend_from_slice(&(q as u32).to_le_bytes());
        }
        if scene.verify_voronoi {
            for &s in &scene.sites {
                digest_buf.extend_from_slice(&s.to_le_bytes());
            }
        }
    }

    xxh3_64(&digest_buf)
}
