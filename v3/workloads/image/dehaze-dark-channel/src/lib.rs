mod dcp;
mod guided_filter;
mod scene;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

use crate::dcp::{compute_dark_channel, estimate_airlight, estimate_initial_transmission};
use crate::guided_filter::color_guided_filter;
use crate::scene::{compute_psnr, synthesize_hazy_scene, RgbPlane, N_PX};
use xxhash_rust::xxh3::xxh3_64;

fn recover_radiance(hazy: &RgbPlane, t: &[f32], airlight: [f32; 3], t0: f32) -> RgbPlane {
    let mut out = RgbPlane::zeros();
    let channels = [
        (&hazy.r, &mut out.r, airlight[0]),
        (&hazy.g, &mut out.g, airlight[1]),
        (&hazy.b, &mut out.b, airlight[2]),
    ];

    for (src, dst, a) in channels {
        #[cfg(target_arch = "wasm32")]
        unsafe {
            let va = f32x4_splat(a);
            let vt0 = f32x4_splat(t0);
            let v_zero = f32x4_splat(0.0);
            let v_one = f32x4_splat(1.0);
            let mut i = 0usize;
            while i + 4 <= N_PX {
                let vi = v128_load(src.as_ptr().add(i) as *const v128);
                let vt = v128_load(t.as_ptr().add(i) as *const v128);
                let denom = f32x4_relaxed_max(vt, vt0);
                let j = f32x4_add(f32x4_div(f32x4_sub(vi, va), denom), va);
                let mask_hi = f32x4_le(j, v_one);
                let clamped_hi = i32x4_relaxed_laneselect(j, v_one, mask_hi);
                let clamped = f32x4_relaxed_max(clamped_hi, v_zero);
                v128_store(dst.as_mut_ptr().add(i) as *mut v128, clamped);
                i += 4;
            }
            while i < N_PX {
                let denom = t[i].max(t0);
                dst[i] = ((src[i] - a) / denom + a).clamp(0.0, 1.0);
                i += 1;
            }
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            for i in 0..N_PX {
                let denom = t[i].max(t0);
                dst[i] = ((src[i] - a) / denom + a).clamp(0.0, 1.0);
            }
        }
    }
    out
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let (clean, hazy, _gt_a) = synthesize_hazy_scene();

    // 1. Dark Channel Prior + Atmospheric Airlight Estimation
    let dark = compute_dark_channel(&hazy, 4);
    let airlight = estimate_airlight(&hazy, &dark);

    // 2. Initial patch-wise transmission map
    let t_init = estimate_initial_transmission(&hazy, airlight, 4, 0.92);

    // 3. Full 3-channel RGB Guided Filter transmission refinement
    let t_refined = color_guided_filter(&hazy, &t_init, 6, 1.0e-3);

    // 4. Scene radiance recovery
    let dehazed = recover_radiance(&hazy, &t_refined, airlight, 0.12);

    // 5. Quality invariant: dehazed scene PSNR must significantly beat hazy input PSNR
    let psnr_hazy = compute_psnr(&clean, &hazy);
    let psnr_dehazed = compute_psnr(&clean, &dehazed);

    if !(psnr_dehazed > psnr_hazy + 2.5) {
        let p0 = (psnr_hazy * 100.0) as u64;
        let p1 = (psnr_dehazed * 100.0) as u64;
        return 0xDEAD_0000_0000_0000 | ((p0 & 0xFFFF) << 16) | (p1 & 0xFFFF);
    }

    // 6. Quantize dehazed RGB + refined transmission and hash with XXH3-64
    let mut bytes = Vec::with_capacity(N_PX * 4 + 32);
    for i in 0..N_PX {
        bytes.push((dehazed.r[i] * 255.0 + 0.5).clamp(0.0, 255.0) as u8);
        bytes.push((dehazed.g[i] * 255.0 + 0.5).clamp(0.0, 255.0) as u8);
        bytes.push((dehazed.b[i] * 255.0 + 0.5).clamp(0.0, 255.0) as u8);
        bytes.push((t_refined[i] * 255.0 + 0.5).clamp(0.0, 255.0) as u8);
    }
    for a in airlight {
        bytes.extend_from_slice(&((a * 10000.0) as u32).to_le_bytes());
    }
    bytes.extend_from_slice(&((psnr_dehazed * 1000.0) as u32).to_le_bytes());

    xxh3_64(&bytes)
}
