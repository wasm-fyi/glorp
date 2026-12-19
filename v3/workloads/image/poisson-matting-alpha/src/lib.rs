mod global_poisson;
mod local_poisson;
mod scene;
mod simd_ops;
mod trimap;

use crate::global_poisson::{build_unknown_mask, run_global_poisson};
use crate::local_poisson::run_local_poisson_refinement;
use crate::scene::{generate_matting_scene, TrimapLabel, IMG_H, IMG_W};
use crate::simd_ops::quantize_alpha_relaxed;
use crate::trimap::{initial_alpha_from_trimap, propagate_fg_bg_chamfer};
use xxhash_rust::xxh3::xxh3_64;

fn unknown_sad_mse(gt: &[f32], pred: &[f32], trimap: &[TrimapLabel]) -> (f32, f32) {
    let mut sad = 0.0f32;
    let mut sse = 0.0f32;
    let mut cnt = 0usize;
    for (i, &lbl) in trimap.iter().enumerate() {
        if lbl == TrimapLabel::Unknown {
            let d = gt[i] - pred[i];
            sad += d.abs();
            sse += d * d;
            cnt += 1;
        }
    }
    if cnt > 0 {
        (sad / cnt as f32, sse / cnt as f32)
    } else {
        (0.0, 0.0)
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let sc = generate_matting_scene();
    let est = propagate_fg_bg_chamfer(&sc);
    let mut alpha = initial_alpha_from_trimap(&sc, &est);
    let unk_mask = build_unknown_mask(&sc.trimap);

    let (sad_init, mse_init) = unknown_sad_mse(&sc.alpha_gt, &alpha, &sc.trimap);

    let res_global = run_global_poisson(&sc, &est, &mut alpha, &unk_mask);
    let (sad_global, _mse_global) = unknown_sad_mse(&sc.alpha_gt, &alpha, &sc.trimap);

    let res_local = run_local_poisson_refinement(&sc, &est, &mut alpha, &unk_mask);
    let (sad_local, mse_local) = unknown_sad_mse(&sc.alpha_gt, &alpha, &sc.trimap);

    // Self-check: Poisson solver must accurately recover alpha matte on the unknown band
    if !(sad_global < 0.25 && sad_local < 0.25 && mse_local <= mse_init + 0.02) {
        let a = (sad_init * 10000.0) as u64;
        let b = (sad_local * 10000.0) as u64;
        return 0xDEAD_0000_0000_0000 | ((a & 0xFFFF_FFFF) << 24) | (b & 0xFFFFFF);
    }

    let mut alpha_u8 = vec![0u8; IMG_W * IMG_H];
    unsafe {
        quantize_alpha_relaxed(&alpha, &mut alpha_u8);
    }
    let h_matte = xxh3_64(&alpha_u8);

    let mut summary = [0u8; 32];
    summary[0..8].copy_from_slice(&h_matte.to_le_bytes());
    summary[8..12].copy_from_slice(&((sad_global * 100000.0) as u32).to_le_bytes());
    summary[12..16].copy_from_slice(&((sad_local * 100000.0) as u32).to_le_bytes());
    summary[16..20].copy_from_slice(&((mse_local * 1000000.0) as u32).to_le_bytes());
    summary[20..24].copy_from_slice(&((res_global * 10000.0) as u32).to_le_bytes());
    summary[24..28].copy_from_slice(&((res_local * 10000.0) as u32).to_le_bytes());
    summary[28..32].copy_from_slice(&(alpha_u8.len() as u32).to_le_bytes());

    xxh3_64(&summary)
}
