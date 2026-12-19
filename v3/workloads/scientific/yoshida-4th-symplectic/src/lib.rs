#![no_std]

mod symplectic;

use core::arch::wasm32::*;
use xxhash_rust::xxh64::xxh64;

use symplectic::{
    nbody_invariants, outer_solar_system_6, yoshida4_henon_step, yoshida4_nbody_step,
    HenonHeilesState,
};

#[inline(never)]
fn relaxed_simd_fold(buf: &[u8], seed: u64) -> u64 {
    let perm = i8x16(4, 15, 1, 10, 7, 13, 2, 8, 14, 0, 11, 5, 9, 3, 12, 6);
    let wt = i8x16(11, 29, 43, 67, 17, 37, 59, 89, 19, 41, 71, 103, 23, 53, 83, 113);
    let mask = i32x4(-1, 0, -1, 0);
    let mut acc = i32x4(
        0x243F_6A88u32 as i32,
        0x85A3_08D3u32 as i32,
        0x1319_8A2Eu32 as i32,
        0x0370_7344u32 as i32,
    );

    let mut i = 0;
    while i + 16 <= buf.len() {
        let v = unsafe { v128_load(buf.as_ptr().add(i) as *const v128) };
        let sw = i8x16_relaxed_swizzle(v, perm);
        let dot = i32x4_relaxed_dot_i8x16_i7x16_add(sw, wt, acc);
        acc = i32x4_relaxed_laneselect(dot, i32x4_add(acc, sw), mask);
        i += 16;
    }

    let l0 = i32x4_extract_lane::<0>(acc) as u32 as u64;
    let l1 = i32x4_extract_lane::<1>(acc) as u32 as u64;
    let l2 = i32x4_extract_lane::<2>(acc) as u32 as u64;
    let l3 = i32x4_extract_lane::<3>(acc) as u32 as u64;
    xxh64(buf, seed) ^ (l0 | (l1 << 32)) ^ ((l2 | (l3 << 32)).rotate_left(17))
}

#[inline]
fn push_q(buf: &mut [u8], pos: &mut usize, val: f64, scale: f64) {
    let q = (val * scale) as i64;
    buf[*pos..*pos + 8].copy_from_slice(&q.to_le_bytes());
    *pos += 8;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut buf = [0u8; 512];
    let mut pos: usize = 0;

    // 1. Long-term 6-body Outer Solar System integration (4000 steps * 5 days = 20000 days)
    let mut bodies = outer_solar_system_6();
    let (e0, l0) = nbody_invariants(&bodies);
    let mut max_rel_de = 0.0f64;

    for step in 0..4000u32 {
        yoshida4_nbody_step(&mut bodies, 5.0);
        if (step & 127) == 127 {
            let (e_cur, _) = nbody_invariants(&bodies);
            let rel = libm::fabs((e_cur - e0) / e0);
            if rel > max_rel_de {
                max_rel_de = rel;
            }
        }
    }
    let (e_end, l_end) = nbody_invariants(&bodies);
    let dl = (l_end - l0).length();

    buf[pos..pos + 8].copy_from_slice(&(if max_rel_de < 1e-8 && dl < 1e-14 { 1u64 } else { 0u64 }).to_le_bytes());
    pos += 8;
    push_q(&mut buf, &mut pos, e_end, 1e12);
    for b in &bodies {
        push_q(&mut buf, &mut pos, b.q.x, 1e8);
        push_q(&mut buf, &mut pos, b.q.y, 1e8);
        push_q(&mut buf, &mut pos, b.q.z, 1e8);
    }

    // 2. Henon-Heiles Hamiltonian across 4 initial conditions (3000 steps each)
    let hh_inits = [
        HenonHeilesState { qx: 0.0, qy: 0.1, px: 0.45, py: 0.0 },
        HenonHeilesState { qx: 0.15, qy: -0.1, px: 0.32, py: 0.25 },
        HenonHeilesState { qx: 0.0, qy: 0.28, px: 0.42, py: 0.05 },
        HenonHeilesState { qx: -0.2, qy: 0.15, px: 0.35, py: -0.2 },
    ];
    for mut st in hh_inits {
        let he0 = st.energy();
        let mut max_de = 0.0f64;
        for _ in 0..3000 {
            yoshida4_henon_step(&mut st, 0.05);
            let de = libm::fabs(st.energy() - he0);
            if de > max_de {
                max_de = de;
            }
        }
        buf[pos..pos + 8].copy_from_slice(&(if max_de < 1e-7 { 1u64 } else { 0u64 }).to_le_bytes());
        pos += 8;
        push_q(&mut buf, &mut pos, st.qx, 1e9);
        push_q(&mut buf, &mut pos, st.qy, 1e9);
        push_q(&mut buf, &mut pos, st.px, 1e9);
        push_q(&mut buf, &mut pos, st.py, 1e9);
    }

    let aligned = (pos + 15) & !15;
    relaxed_simd_fold(&buf[..aligned], 0x9E37_79B9_7F4A_7C15)
}

#[panic_handler]
fn panic(_info: &core::panic::PanicInfo) -> ! {
    loop {}
}
