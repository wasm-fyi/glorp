#![no_std]

extern crate alloc;

mod alloc_bump;
mod dce;
mod synth;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn mix_u64(h: u64, v: u64) -> u64 {
    let mut x = h ^ v.wrapping_mul(0x9E37_79B9_7F4A_7C15);
    x = x.rotate_left(27).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    x
}

fn run_suite() -> u64 {
    let mut h = 0x517C_C1B7_2722_0A95u64;

    // KAT 1: Dead cycle + unused passive data pruning
    let (kat0, spec0) = synth::build_kat_cycle_module();
    let Ok(res0) = dce::run_dce_pass(&kat0) else {
        return 0xDEAD_0001;
    };
    if res0.stats.orig_funcs != spec0.num_funcs
        || res0.stats.live_funcs != spec0.live_expected
        || res0.stats.live_datas != spec0.data_live_expected
    {
        return 0xDEAD_0002;
    }
    h = mix_u64(h, xxh3_64(&res0.wasm));
    h = mix_u64(h, (res0.stats.pruned_funcs as u64) << 32 | (res0.stats.pruned_datas as u64));

    // KAT 2: Indirect table call + start section root + passive elem pruning
    let (kat1, spec1) = synth::build_kat_indirect_start_module();
    let Ok(res1) = dce::run_dce_pass(&kat1) else {
        return 0xDEAD_0003;
    };
    if res1.stats.orig_funcs != spec1.num_funcs
        || res1.stats.live_funcs != spec1.live_expected
        || res1.stats.live_datas != spec1.data_live_expected
    {
        return 0xDEAD_0004;
    }
    h = mix_u64(h, xxh3_64(&res1.wasm));
    h = mix_u64(h, (res1.stats.pruned_funcs as u64) << 32 | (res1.stats.live_funcs as u64));

    // Procedural whole-module DCE sweep across 6 multi-function modules (32..64 funcs)
    for idx in 0..6u64 {
        let seed = 0xDCEC_0DEC_A110_0001u64 ^ idx.wrapping_mul(0x9E37_79B9_7F4A_7C15);
        let n_funcs = 32 + (idx as u32) * 6;
        let mod_bytes = synth::build_procedural_module(seed, n_funcs);
        let Ok(out) = dce::run_dce_pass(&mod_bytes) else {
            return 0xDEAD_1000 | idx;
        };
        if out.stats.pruned_funcs == 0
            || out.stats.live_funcs > n_funcs / 2
            || out.stats.pruned_bytes >= out.stats.orig_bytes
        {
            return 0xDEAD_2000 | idx;
        }
        // Idempotency invariant: running DCE a second time on already-pruned module prunes 0 functions!
        let Ok(out2) = dce::run_dce_pass(&out.wasm) else {
            return 0xDEAD_3000 | idx;
        };
        if out2.stats.pruned_funcs != 0 || out2.stats.live_funcs != out.stats.live_funcs {
            return 0xDEAD_4000 | idx;
        }

        h = mix_u64(h, xxh3_64(&out.wasm));
        h = mix_u64(
            h,
            ((out.stats.live_funcs as u64) << 32) | (out.stats.pruned_bytes as u64),
        );
    }

    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();
    run_suite()
}
