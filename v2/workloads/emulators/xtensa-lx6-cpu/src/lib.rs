mod state;
mod decode;
mod programs;

use core::arch::wasm32::*;
use xxhash_rust::xxh3::xxh3_64;
use state::{XtensaLx6, DRAM_BASE};
use decode::step;
use programs::load_xtensa_workload;

#[inline(never)]
unsafe fn simd128_dram_digest(ptr: *const u8, len: usize, seed: u32) -> u64 {
    let mut acc0 = i32x4(
        0x9E3779B9u32 as i32,
        0x85EBCA6Bu32 as i32,
        0xC2B2AE35u32 as i32,
        0x27D4EB2Fu32 as i32,
    );
    let mut acc1 = i32x4(
        0x165667B1u32 as i32,
        0x243F6A88u32 as i32,
        0x85A308D3u32 as i32,
        0x13198A2Eu32 as i32,
    );
    let vseed = i32x4_splat(seed as i32);
    let mult = i32x4(0x01000193, 0x1B873593, 0x2C1B3C6D, 0x297A2D39);
    acc0 = v128_xor(acc0, vseed);
    acc1 = i32x4_add(acc1, vseed);

    let chunks = len / 16;
    for i in 0..chunks {
        let v = v128_load(ptr.add(i * 16) as *const v128);
        let x = v128_xor(acc0, v);
        acc0 = i32x4_add(i32x4_mul(x, mult), i32x4_shr(acc1, 7));
        acc1 = v128_xor(i32x4_shl(acc1, 5), acc0);
    }

    let l0 = (i32x4_extract_lane::<0>(acc0) as u32) ^ (i32x4_extract_lane::<3>(acc1) as u32);
    let l1 = (i32x4_extract_lane::<1>(acc0) as u32) ^ (i32x4_extract_lane::<2>(acc1) as u32);
    let l2 = (i32x4_extract_lane::<2>(acc0) as u32) ^ (i32x4_extract_lane::<1>(acc1) as u32);
    let l3 = (i32x4_extract_lane::<3>(acc0) as u32) ^ (i32x4_extract_lane::<0>(acc1) as u32);

    let hi = ((l0 as u64) << 32) | (l1 as u64);
    let lo = ((l2 as u64) << 32) | (l3 as u64);
    hi ^ lo.wrapping_mul(0x9E3779B97F4A7C15)
}

#[inline(always)]
fn mix64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut cpu = XtensaLx6::new();
    let mut total: u64 = 0xCBF29CE484222325;
    let seeds = [0xE57326A0u32, 0x10C6BEEFu32];

    for &seed in &seeds {
        load_xtensa_workload(&mut cpu, seed);
        for _ in 0..200_000 {
            step(&mut cpu);
            if cpu.halted {
                break;
            }
        }

        // Verify window spill/fill and zero-overhead loop were genuinely exercised
        if cpu.window_spills == 0 || cpu.window_fills == 0 || cpu.loop_iters == 0 {
            return 0xDEAD_E573;
        }

        total = mix64(total, cpu.insns);
        total = mix64(total, cpu.narrow_insns);
        total = mix64(total, cpu.loop_iters);
        total = mix64(total, cpu.window_spills);
        total = mix64(total, cpu.window_fills);
        total = mix64(total, cpu.calls);
        for i in 0..4 {
            total = mix64(total, cpu.read32(DRAM_BASE + 0x3000 + i * 4) as u64);
        }

        let dram_digest = unsafe { simd128_dram_digest(cpu.mem.as_ptr(), 0x4000, seed) };
        total = mix64(total, dram_digest);
        total = mix64(total, xxh3_64(&cpu.mem[0x3000..0x3800]));
    }

    total
}
