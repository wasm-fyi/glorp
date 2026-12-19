mod bottleneck;
mod conv_simd;
mod weights;

use bottleneck::BottleneckBlock;
use conv_simd::{classifier_head, conv3x3_simd, global_avg_pool_simd, maxpool3x3_s2, quantize_simd_i32};
use rand_chacha::ChaCha8Rng;
use rand_core::SeedableRng;
use weights::{Conv2dFolded, LinearLayer};
use xxhash_rust::xxh3::xxh3_64;

fn synthesize_rgb_image(h: usize, w: usize) -> Vec<f32> {
    let hw = h * w;
    let mut img = vec![0.0f32; 3 * hw];
    for y in 0..h {
        let fy = (y as f32) / (h as f32);
        for x in 0..w {
            let fx = (x as f32) / (w as f32);
            let idx = y * w + x;
            // Gabor-like oriented spatial patterns across R, G, B
            img[idx] = 0.65 * libm::sinf(fx * 9.0 + fy * 4.5) + 0.35 * (fx - 0.5);
            img[hw + idx] = 0.65 * libm::cosf(fy * 11.0 - fx * 3.0) + 0.25 * (fy - 0.5);
            img[2 * hw + idx] = 0.5 * libm::sinf((fx + fy) * 14.0) - 0.2 * (fx * fy);
        }
    }
    img
}

fn hash_tensor_quantized(acc: u64, data: &[f32], scale: f32) -> u64 {
    let mut q = vec![0i32; data.len()];
    quantize_simd_i32(data, scale, &mut q);
    let bytes = unsafe { core::slice::from_raw_parts(q.as_ptr() as *const u8, q.len() * 4) };
    let h = xxh3_64(bytes);
    acc.rotate_left(13) ^ h.wrapping_mul(0x9E37_79B9_7F4A_7C15)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(0x5245_534E_4554_5035);

    // Build ResNet-50 folded-BN backbone
    let stem_conv = Conv2dFolded::new_folded(3, 32, 3, 2, 1, &mut rng);

    let stage1 = [
        BottleneckBlock::new(32, 16, 64, 1, &mut rng),
        BottleneckBlock::new(64, 16, 64, 1, &mut rng),
    ];
    let stage2 = [
        BottleneckBlock::new(64, 32, 128, 2, &mut rng),
        BottleneckBlock::new(128, 32, 128, 1, &mut rng),
    ];
    let stage3 = [
        BottleneckBlock::new(128, 64, 256, 2, &mut rng),
    ];

    let head = LinearLayer::new(256, 64, &mut rng);

    // Synthesize 3x32x32 input image
    let input = synthesize_rgb_image(32, 32);
    let mut hash: u64 = 0xD1B5_4A32_D192_ED03;

    // 1. Stem: 3x32x32 -> 32x16x16 -> MaxPool -> 32x8x8
    let mut stem_out = vec![0.0f32; 32 * 16 * 16];
    let (sh, sw) = conv3x3_simd(&stem_conv, &input, 32, 32, true, &mut stem_out);
    let mut feat = vec![0.0f32; 32 * 8 * 8];
    let (mut cur_h, mut cur_w) = maxpool3x3_s2(&stem_out, 32, sh, sw, &mut feat);
    hash = hash_tensor_quantized(hash, &feat, 1024.0);

    // 2. Stage 1 (8x8x64)
    for blk in &stage1 {
        let (next_feat, nh, nw) = blk.forward(&feat, cur_h, cur_w);
        feat = next_feat;
        cur_h = nh;
        cur_w = nw;
    }
    hash = hash_tensor_quantized(hash, &feat, 1024.0);

    // 3. Stage 2 (4x4x128)
    for blk in &stage2 {
        let (next_feat, nh, nw) = blk.forward(&feat, cur_h, cur_w);
        feat = next_feat;
        cur_h = nh;
        cur_w = nw;
    }
    hash = hash_tensor_quantized(hash, &feat, 1024.0);

    // 4. Stage 3 (2x2x256)
    for blk in &stage3 {
        let (next_feat, nh, nw) = blk.forward(&feat, cur_h, cur_w);
        feat = next_feat;
        cur_h = nh;
        cur_w = nw;
    }
    hash = hash_tensor_quantized(hash, &feat, 1024.0);

    // 5. Global Average Pool (256) + Classifier Head (64 classes)
    let mut pooled = vec![0.0f32; 256];
    global_avg_pool_simd(&feat, 256, cur_h * cur_w, &mut pooled);
    hash = hash_tensor_quantized(hash, &pooled, 4096.0);

    let mut probs = vec![0.0f32; 64];
    classifier_head(&head, &pooled, &mut probs);
    hash = hash_tensor_quantized(hash, &probs, 65536.0);

    // Find top-1 predicted class
    let mut best_cls: u64 = 0;
    let mut best_p = -1.0f32;
    for (idx, &p) in probs.iter().enumerate() {
        if p > best_p {
            best_p = p;
            best_cls = idx as u64;
        }
    }

    hash ^ best_cls.wrapping_mul(0xBF58_476D_1CE4_E5B9)
}
