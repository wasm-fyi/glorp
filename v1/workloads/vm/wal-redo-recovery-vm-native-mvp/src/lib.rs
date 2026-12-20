mod aries;
mod page;
mod wal;

use crate::aries::{generate_crash_scenario, run_aries_recovery};
use crate::page::{NUM_PAGES, PAGE_HDR_SIZE, PAGE_SIZE};
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut final_hash: u64 = 14695981039346656037;

    for round in 0..4u64 {
        let mut sc = generate_crash_scenario(0x243f6a8885a308d3 ^ (round.wrapping_mul(0x9e3779b97f4a7c15)));
        let stats = run_aries_recovery(&mut sc.disk_pool, &mut sc.wal, sc.last_ckpt_offset);

        if !stats.torn_tail_detected || stats.redo_applied == 0 || stats.undo_clrs_written == 0 {
            return 0xDEAD0007;
        }

        // Verify recovered user payload bytes [PAGE_HDR_SIZE..PAGE_SIZE) match oracle byte-for-byte
        for pid in 0..NUM_PAGES {
            let got = &sc.disk_pool.pages[pid].data[PAGE_HDR_SIZE..PAGE_SIZE];
            let exp = &sc.oracle_clean_pool.pages[pid].data[PAGE_HDR_SIZE..PAGE_SIZE];
            if got != exp {
                return 0xDEAD0008;
            }
            final_hash = final_hash.wrapping_mul(1099511628211) ^ xxh64(got, pid as u64);
        }

        final_hash ^= stats.analyzed_records
            ^ (stats.redo_applied << 16)
            ^ (stats.fpi_restored << 32)
            ^ (stats.undo_clrs_written << 48);
    }

    final_hash
}
