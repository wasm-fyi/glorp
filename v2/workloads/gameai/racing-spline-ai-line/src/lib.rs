mod controller;
mod optimizer;
mod speed_profile;
mod track;

use core::arch::wasm32::*;
use controller::simulate_ai_driver;
use optimizer::optimize_minimum_curvature;
use speed_profile::compute_speed_profile;
use track::{Track, TRACK_N};
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest_buf = [0u8; 2 * (TRACK_N * 4 + 32)];
    let mut cursor = 0usize;

    for variant in 0..2u32 {
        let trk = Track::build(variant);
        let line = optimize_minimum_curvature(&trk, 1.05);
        let prof = compute_speed_profile(&trk, &line);
        let tel = simulate_ai_driver(&line, &prof);

        // Quantize racing offsets & speeds via SIMD128 f32x4 -> i32x4 (uses sat-f2i & simd128)
        let scale_a = f32x4_splat(1000.0);
        let scale_v = f32x4_splat(100.0);
        let mut i = 0;
        while i < TRACK_N {
            unsafe {
                let va = v128_load(line.alpha.as_ptr().add(i) as *const v128);
                let vv = v128_load(prof.v_profile.as_ptr().add(i) as *const v128);
                let qa = i32x4_trunc_sat_f32x4(f32x4_mul(va, scale_a));
                let qv = i32x4_trunc_sat_f32x4(f32x4_mul(vv, scale_v));
                let mixed = i32x4_add(i32x4_shl(qv, 12), qa);
                let mut tmp = [0i32; 4];
                v128_store(tmp.as_mut_ptr() as *mut v128, mixed);
                for lane in 0..4 {
                    let b = tmp[lane].to_le_bytes();
                    digest_buf[cursor] = b[0] ^ prof.brake_zones[i + lane];
                    digest_buf[cursor + 1] = b[1];
                    digest_buf[cursor + 2] = b[2];
                    digest_buf[cursor + 3] = b[3];
                    cursor += 4;
                }
            }
            i += 4;
        }

        let summary: [u32; 8] = [
            (line.total_kappa2 * 1000.0) as u32,
            (prof.lap_time_s * 1000.0) as u32,
            tel.total_ticks,
            tel.brake_ticks,
            (tel.max_cte * 1000.0) as u32,
            (tel.avg_speed * 1000.0) as u32,
            (tel.final_pos.x * 100.0) as i32 as u32,
            (tel.final_speed * 1000.0) as u32,
        ];
        for v in summary {
            let b = v.to_le_bytes();
            digest_buf[cursor..cursor + 4].copy_from_slice(&b);
            cursor += 4;
        }
    }

    xxh3_64(&digest_buf[..cursor])
}
