#![no_std]

mod combustion;
mod rosenbrock;

use core::arch::wasm32::*;
use nalgebra::SVector;
use xxhash_rust::xxh64::xxh64;

use combustion::{CombustionSystem, OregonatorRingSystem, RobertsonSystem};
use rosenbrock::{integrate_rosenbrock_w, Rodas4Stats};

#[inline(never)]
fn relaxed_simd_digest_bytes(buf: &[u8]) -> u64 {
    let perm = i8x16(5, 12, 3, 14, 0, 9, 7, 15, 2, 11, 4, 1, 13, 6, 8, 10);
    let weights = i8x16(13, 29, 41, 61, 17, 37, 53, 79, 19, 43, 67, 97, 23, 47, 71, 101);
    let mut acc = i32x4(0x243F_6A88u32 as i32, 0x85A3_08D3u32 as i32, 0x1319_8A2Eu32 as i32, 0x0370_7344u32 as i32);
    let mask = i32x4(-1, 0, -1, 0);

    let mut i = 0;
    while i + 16 <= buf.len() {
        let v = unsafe { v128_load(buf.as_ptr().add(i) as *const v128) };
        let sw = i8x16_relaxed_swizzle(v, perm);
        let dot = i32x4_relaxed_dot_i8x16_i7x16_add(sw, weights, acc);
        acc = i32x4_relaxed_laneselect(dot, i32x4_add(acc, sw), mask);
        i += 16;
    }

    let l0 = i32x4_extract_lane::<0>(acc) as u32 as u64;
    let l1 = i32x4_extract_lane::<1>(acc) as u32 as u64;
    let l2 = i32x4_extract_lane::<2>(acc) as u32 as u64;
    let l3 = i32x4_extract_lane::<3>(acc) as u32 as u64;
    let xxh = xxh64(buf, 0x9E37_79B9_7F4A_7C15);
    xxh ^ (l0 | (l1 << 32)) ^ ((l2 | (l3 << 32)).rotate_left(19))
}

#[inline]
fn pack_quantized(buf: &mut [u8], pos: &mut usize, val: f64, scale: f64) {
    let q = (val * scale) as i64;
    let bytes = q.to_le_bytes();
    buf[*pos..*pos + 8].copy_from_slice(&bytes);
    *pos += 8;
}

fn fold_stats(buf: &mut [u8], pos: &mut usize, st: &Rodas4Stats, dim: usize) {
    buf[*pos..*pos + 4].copy_from_slice(&st.accepted_steps.to_le_bytes());
    *pos += 4;
    buf[*pos..*pos + 4].copy_from_slice(&st.rejected_steps.to_le_bytes());
    *pos += 4;
    buf[*pos..*pos + 4].copy_from_slice(&st.lu_factorizations.to_le_bytes());
    *pos += 4;
    for i in 0..dim {
        pack_quantized(buf, pos, st.final_state[i], 1.0e8);
    }
    pack_quantized(buf, pos, st.min_dt, 1.0e10);
    pack_quantized(buf, pos, st.max_dt, 1.0e6);
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut out_buf = [0u8; 512];
    let mut pos: usize = 0;

    // 1. Robertson stiff chemical kinetics over [0, 1e4]
    let rob = RobertsonSystem;
    let y0_rob = SVector::<f64, 3>::new(1.0, 0.0, 0.0);
    let st_rob = integrate_rosenbrock_w(&rob, y0_rob, 0.0, 1.0e4, 1.0e-4, 1.0e-7, 1.0e-9, 4000);
    fold_stats(&mut out_buf, &mut pos, &st_rob, 3);

    // 2. Stiff H2-O2 combustion kinetics across 2 ambient/heat-loss regimes
    for idx in 0..2 {
        let comb = CombustionSystem {
            heat_loss: if idx == 0 { 0.8 } else { 1.6 },
            t_amb: if idx == 0 { 1.15 } else { 1.25 },
        };
        let y0_comb = SVector::<f64, 6>::new(1.0, 0.5, 1.0e-4, 1.0e-4, 0.0, 1.05);
        let st_comb = integrate_rosenbrock_w(&comb, y0_comb, 0.0, 0.05, 1.0e-6, 1.0e-6, 1.0e-9, 4000);
        fold_stats(&mut out_buf, &mut pos, &st_comb, 6);
    }

    // 3. Coupled 4-cell Oregonator stiff oscillatory ring (8-state)
    let oreg = OregonatorRingSystem {
        eps: 1.0e-2,
        q: 8.0e-4,
        f: 1.0,
        coupling: 0.05,
    };
    let y0_oreg = SVector::<f64, 8>::from_column_slice(&[0.5, 0.2, 0.9, 0.3, 0.4, 0.6, 1.1, 0.25]);
    let st_oreg = integrate_rosenbrock_w(&oreg, y0_oreg, 0.0, 12.0, 1.0e-4, 1.0e-6, 1.0e-8, 4000);
    fold_stats(&mut out_buf, &mut pos, &st_oreg, 8);

    let len = (pos + 15) & !15;
    relaxed_simd_digest_bytes(&out_buf[..len])
}

#[panic_handler]
fn panic(_info: &core::panic::PanicInfo) -> ! {
    loop {}
}
