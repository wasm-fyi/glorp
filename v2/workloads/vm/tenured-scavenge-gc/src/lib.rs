mod card_simd;
mod heap;
mod mutator;
mod scavenge;

use crate::heap::GcHeap;
use crate::mutator::run_mutator_workload;
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut heap = GcHeap::new();
    let graph_hash = run_mutator_workload(&mut heap);

    let mut summary = [0u64; 6];
    summary[0] = graph_hash;
    summary[1] = heap.minor_gcs;
    summary[2] = heap.major_gcs;
    summary[3] = heap.promoted_objs;
    summary[4] = heap.dirty_cards_scanned;
    summary[5] = heap.alloc_count ^ (heap.live_old_bytes as u64);

    let bytes = unsafe {
        core::slice::from_raw_parts(summary.as_ptr() as *const u8, core::mem::size_of_val(&summary))
    };
    xxh64(bytes, 0x9e3779b97f4a7c15)
}
