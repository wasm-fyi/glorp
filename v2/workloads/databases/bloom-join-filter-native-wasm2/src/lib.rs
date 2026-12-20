#![no_std]

mod bloom;
mod join;

use bloom::BloomFilter;
use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use join::HashJoinTable;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct JoinEngine {
    bloom: BloomFilter,
    ht: HashJoinTable,
}

static ENGINE: StateCell<JoinEngine> = StateCell(UnsafeCell::new(JoinEngine {
    bloom: BloomFilter::new(),
    ht: HashJoinTable::new(),
}));

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // SAFETY: single-threaded Wasm core module; state is cleared at start of every call.
    let eng = unsafe { &mut *ENGINE.0.get() };
    eng.bloom.clear();
    eng.ht.clear();

    const BUILD_ROWS: usize = 3500;
    const PROBE_ROWS: usize = 32768;

    let mut rng: u64 = 0xB100_D101_4A51_2026;
    let mut build_keys = [0u64; BUILD_ROWS];

    // 1. Build phase: populate hash-join table & semi-join Bloom pushdown filter
    let mut i = 0usize;
    while i < BUILD_ROWS {
        let key = (splitmix64(&mut rng) % 100_000) + 1;
        let payload = (splitmix64(&mut rng) & 0xFFFF) + 1;
        build_keys[i] = key;
        eng.ht.insert(key, payload);
        eng.bloom.insert(key);
        i += 1;
    }

    // 2. Probe phase with Bloom pushdown (skip hash-join probe when Bloom rejects)
    let mut bloom_passed: u64 = 0;
    let mut bloom_rejected: u64 = 0;
    let mut join_matches: u64 = 0;
    let mut join_sum: u64 = 0;

    let mut probe_rng: u64 = 0x50BE_7A81_E5CA_9911;
    let mut p = 0usize;
    while p < PROBE_ROWS {
        let roll = splitmix64(&mut probe_rng);
        let probe_key = if (roll & 7) == 0 {
            // ~12.5% guaranteed matching build-side keys
            build_keys[(roll as usize >> 3) % BUILD_ROWS]
        } else {
            // Random key space with mostly non-matching probe keys
            (roll % 500_000) + 1
        };
        let probe_val = ((roll >> 20) & 0xFF) + 1;

        if eng.bloom.may_contain(probe_key) {
            bloom_passed += 1;
            if let Some(build_payload) = eng.ht.probe(probe_key) {
                join_matches += 1;
                join_sum = join_sum.wrapping_add(build_payload.wrapping_mul(probe_val));
            }
        } else {
            bloom_rejected += 1;
        }
        p += 1;
    }

    // 3. Cross-check zero false negatives against direct hash-join scan
    let mut ref_matches: u64 = 0;
    let mut ref_sum: u64 = 0;
    let mut ref_rng: u64 = 0x50BE_7A81_E5CA_9911;
    let mut r = 0usize;
    while r < PROBE_ROWS {
        let roll = splitmix64(&mut ref_rng);
        let probe_key = if (roll & 7) == 0 {
            build_keys[(roll as usize >> 3) % BUILD_ROWS]
        } else {
            (roll % 500_000) + 1
        };
        let probe_val = ((roll >> 20) & 0xFF) + 1;
        if let Some(build_payload) = eng.ht.probe(probe_key) {
            ref_matches += 1;
            ref_sum = ref_sum.wrapping_add(build_payload.wrapping_mul(probe_val));
        }
        r += 1;
    }

    if join_matches != ref_matches || join_sum != ref_sum || bloom_rejected == 0 {
        return 0xDEAD_B100_0000_0001;
    }

    let mut h = eng.bloom.digest();
    for v in [bloom_passed, bloom_rejected, join_matches, join_sum] {
        h ^= v;
        h = h.wrapping_mul(1099511628211);
    }
    h
}
