mod em_inpaint;
mod nnf;
mod pyramid;
mod scene;
mod simd_ops;

use crate::em_inpaint::run_multiscale_em_inpaint;
use crate::scene::{generate_scene, IMG_H, IMG_W};
use crate::simd_ops::quantize_rgb_relaxed;
use xxhash_rust::xxh3::xxh3_64;

fn hole_mse(gt: &[f32], pred: &[f32], mask: &[bool]) -> f32 {
    let mut sum = 0.0f32;
    let mut cnt = 0usize;
    for (idx, &is_hole) in mask.iter().enumerate() {
        if is_hole {
            let p = idx * 3;
            for c in 0..3 {
                let d = gt[p + c] - pred[p + c];
                sum += d * d;
            }
            cnt += 3;
        }
    }
    if cnt > 0 { sum / cnt as f32 } else { 0.0 }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let sc = generate_scene();
    let mse_before = hole_mse(&sc.ground_truth.data, &sc.masked.data, &sc.mask);

    let (inpainted, nnf, stats) = run_multiscale_em_inpaint(&sc.masked, &sc.mask);
    let mse_after = hole_mse(&sc.ground_truth.data, &inpainted.data, &sc.mask);

    // Self-check: PatchMatch EM inpainting must substantially reduce hole MSE
    if !(mse_after < mse_before * 0.45) {
        let a = (mse_before * 1e6) as u64;
        let b = (mse_after * 1e6) as u64;
        return 0xDEAD_0000_0000_0000 | ((a & 0xFFFF_FFFF) << 24) | (b & 0xFFFFFF);
    }

    let mut rgb_u8 = vec![0u8; IMG_W * IMG_H * 3];
    unsafe {
        quantize_rgb_relaxed(&inpainted.data, &mut rgb_u8);
    }
    let h_img = xxh3_64(&rgb_u8);

    let mut nnf_bytes = Vec::with_capacity(nnf.entries.len() * 4);
    for (idx, &is_hole) in sc.mask.iter().enumerate() {
        if is_hole {
            let e = nnf.entries[idx];
            nnf_bytes.extend_from_slice(&e.sx.to_le_bytes());
            nnf_bytes.extend_from_slice(&e.sy.to_le_bytes());
        }
    }
    let h_nnf = xxh3_64(&nnf_bytes);

    let mut summary = [0u8; 40];
    summary[0..8].copy_from_slice(&h_img.to_le_bytes());
    summary[8..16].copy_from_slice(&h_nnf.to_le_bytes());
    summary[16..24].copy_from_slice(&stats.total_nnf_queries.to_le_bytes());
    summary[24..28].copy_from_slice(&((mse_after * 1e6) as u32).to_le_bytes());
    summary[28..32].copy_from_slice(&((stats.mean_final_ssd * 1e4) as u32).to_le_bytes());
    summary[32..40].copy_from_slice(&(nnf_bytes.len() as u64).to_le_bytes());

    xxh3_64(&summary)
}
