#![no_std]

mod deque;
mod dna;
mod sketch;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use deque::MonotonicDeque;
use dna::{generate_reference_dna, mutate_read};
use sketch::{
    extract_minimizers, sort_u64, sorted_intersection_count, verify_against_bruteforce, Minimizer,
};
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

const REF_LEN: usize = 32768;
const READ_LEN: usize = 2048;
const MAX_MINIMIZERS: usize = 8192;

struct SketchWorkspace {
    reference: [u8; REF_LEN],
    read_buf: [u8; READ_LEN],
    deque: MonotonicDeque,
    ref_mins: [Minimizer; MAX_MINIMIZERS],
    read_mins: [Minimizer; MAX_MINIMIZERS],
    ref_hashes: [u64; MAX_MINIMIZERS],
    read_hashes: [u64; MAX_MINIMIZERS],
}

static WORKSPACE: StateCell<SketchWorkspace> = StateCell(UnsafeCell::new(SketchWorkspace {
    reference: [b'A'; REF_LEN],
    read_buf: [b'A'; READ_LEN],
    deque: MonotonicDeque::new(),
    ref_mins: [Minimizer {
        hash: 0,
        pos: 0,
        strand: 0,
    }; MAX_MINIMIZERS],
    read_mins: [Minimizer {
        hash: 0,
        pos: 0,
        strand: 0,
    }; MAX_MINIMIZERS],
    ref_hashes: [0; MAX_MINIMIZERS],
    read_hashes: [0; MAX_MINIMIZERS],
}));

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };

    generate_reference_dna(&mut ws.reference, 0x2026_1218_CAFE_BABEu64);

    // Self-check monotonic deque against brute-force window minima on 200bp slice
    if !verify_against_bruteforce(&ws.reference[0..200], 15, 10, &mut ws.deque) {
        return 0xDEAD_0001;
    }
    if !verify_against_bruteforce(&ws.reference[128..328], 19, 7, &mut ws.deque) {
        return 0xDEAD_0002;
    }

    let configs: [(usize, usize); 3] = [(10, 15), (5, 21), (15, 19)];
    let mut hasher = Xxh64::new(0x9E37_79B9_7F4A_7C15);

    for (cfg_idx, &(w, k)) in configs.iter().enumerate() {
        let n_ref = extract_minimizers(
            &ws.reference,
            k,
            w,
            &mut ws.deque,
            &mut ws.ref_mins,
        );
        if n_ref == 0 {
            return 0xDEAD_0003;
        }

        // Hash extracted minimizers and prepare sorted sketch hashes
        for i in 0..n_ref {
            let m = ws.ref_mins[i];
            ws.ref_hashes[i] = m.hash;
            hasher.update(&m.hash.to_le_bytes());
            hasher.update(&m.pos.to_le_bytes());
            hasher.update(&[m.strand]);
        }
        sort_u64(&mut ws.ref_hashes[..n_ref]);

        // Extract sketches from 12 simulated noisy long reads and measure containment against reference
        for r_idx in 0..12usize {
            let start = (r_idx * 2411 + cfg_idx * 503) % (REF_LEN - READ_LEN - 64);
            let rlen = mutate_read(
                &ws.reference,
                &mut ws.read_buf,
                start,
                0xA5A5_1234_0000_0000u64 ^ ((cfg_idx as u64) << 16) ^ (r_idx as u64),
            );
            let n_read = extract_minimizers(
                &ws.read_buf[..rlen],
                k,
                w,
                &mut ws.deque,
                &mut ws.read_mins,
            );
            for i in 0..n_read {
                ws.read_hashes[i] = ws.read_mins[i].hash;
            }
            sort_u64(&mut ws.read_hashes[..n_read]);

            let shared = sorted_intersection_count(
                &ws.ref_hashes[..n_ref],
                &ws.read_hashes[..n_read],
            );
            // A read derived from the reference with ~2% error rate must share substantial anchors
            if shared == 0 {
                return 0xDEAD_0004;
            }

            hasher.update(&(n_read as u64).to_le_bytes());
            hasher.update(&(shared as u64).to_le_bytes());
        }
    }

    hasher.digest()
}
