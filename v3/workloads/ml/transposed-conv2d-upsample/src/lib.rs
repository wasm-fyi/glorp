mod bilinear;
mod conv_transpose;

use bilinear::{bilinear_upsample_2d, checkerboard_artifact_metric, resize_conv_upsample_block};
use conv_transpose::{
    conv2d_nchw, conv_transpose2d_nchw, inner_product, leaky_relu_inplace, Tensor3D,
};
use libm::fabsf;
use xxhash_rust::xxh64::xxh64;

struct SplitMix64 {
    state: u64,
}

impl SplitMix64 {
    fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    fn next_u64(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    fn next_f32(&mut self, low: f32, high: f32) -> f32 {
        let u = ((self.next_u64() >> 40) as f32) * (1.0 / 16_777_216.0);
        low + (high - low) * u
    }
}

fn fill_weights(len: usize, rng: &mut SplitMix64, scale: f32) -> Vec<f32> {
    let mut v = Vec::with_capacity(len);
    for _ in 0..len {
        v.push(rng.next_f32(-scale, scale));
    }
    v
}

#[inline]
fn quantize_f32(v: f32, scale: f32) -> i32 {
    if !v.is_finite() {
        return 0;
    }
    let s = (v as f64) * (scale as f64);
    let c = s.clamp(-2_000_000_000.0, 2_000_000_000.0);
    if c >= 0.0 {
        (c + 0.5) as i32
    } else {
        (c - 0.5) as i32
    }
}

fn run_decoder_pipeline(seed: u64) -> u64 {
    let mut rng = SplitMix64::new(seed);

    // 1. Latent input feature map: 16 channels x 8 x 8
    let mut latent = Tensor3D::zeros(16, 8, 8);
    for (idx, val) in latent.data.iter_mut().enumerate() {
        let ch = idx / 64;
        let rem = idx % 64;
        let y = rem / 8;
        let x = rem % 8;
        *val = rng.next_f32(-0.8, 0.8) + 0.25 * (((y + x + ch) % 3) as f32 - 1.0);
    }

    // 2. Path A: 3-stage Strided Transposed 2D Conv Decoder (8x8 -> 16x16 -> 32x32 -> 64x64)
    // Stage 1: ConvTranspose2d(16 -> 12, k=4, stride=2, pad=1) => 12 x 16 x 16
    let w_t1 = fill_weights(16 * 12 * 16, &mut rng, 0.12);
    let b_t1 = fill_weights(12, &mut rng, 0.04);
    let mut t1 = conv_transpose2d_nchw(&latent, &w_t1, Some(&b_t1), 12, 4, 4, 2, 1, 0);
    leaky_relu_inplace(&mut t1.data, 0.125);

    // Stage 2: ConvTranspose2d(12 -> 8, k=3, stride=2, pad=1, out_pad=1) => 8 x 32 x 32
    let w_t2 = fill_weights(12 * 8 * 9, &mut rng, 0.15);
    let b_t2 = fill_weights(8, &mut rng, 0.04);
    let mut t2 = conv_transpose2d_nchw(&t1, &w_t2, Some(&b_t2), 8, 3, 3, 2, 1, 1);
    leaky_relu_inplace(&mut t2.data, 0.125);

    // Stage 3: ConvTranspose2d(8 -> 4, k=4, stride=2, pad=1) => 4 x 64 x 64
    let w_t3 = fill_weights(8 * 4 * 16, &mut rng, 0.18);
    let b_t3 = fill_weights(4, &mut rng, 0.04);
    let t3 = conv_transpose2d_nchw(&t2, &w_t3, Some(&b_t3), 4, 4, 4, 2, 1, 0);

    // 3. Path B: Checkerboard-free Resize-Conv Decoder (8x8 -> 16x16 -> 32x32 -> 64x64)
    let w_r1 = fill_weights(12 * 16 * 9, &mut rng, 0.14);
    let w_r2 = fill_weights(8 * 12 * 9, &mut rng, 0.16);
    let w_r3 = fill_weights(4 * 8 * 9, &mut rng, 0.18);

    let r1 = resize_conv_upsample_block(&latent, &w_r1, 12, false);
    let r2 = resize_conv_upsample_block(&r1, &w_r2, 8, true);
    let r3 = resize_conv_upsample_block(&r2, &w_r3, 4, false);

    // Compare standalone bilinear modes (align_corners=false vs true)
    let bi_half = bilinear_upsample_2d(&latent, 24, 24, false);
    let bi_align = bilinear_upsample_2d(&latent, 24, 24, true);

    // 4. Mathematical Adjoint Gradient Check: <Conv2d(x), y> == <x, ConvTranspose2d(y)>
    // Using Conv2d(in_c=4, out_c=8, k=4, stride=2, pad=1) on 16x16 -> 8x8
    let mut adj_x = Tensor3D::zeros(4, 16, 16);
    for v in adj_x.data.iter_mut() {
        *v = rng.next_f32(-1.0, 1.0);
    }
    let mut adj_y = Tensor3D::zeros(8, 8, 8);
    for v in adj_y.data.iter_mut() {
        *v = rng.next_f32(-1.0, 1.0);
    }
    let w_adj = fill_weights(8 * 4 * 16, &mut rng, 0.25);
    let fwd = conv2d_nchw(&adj_x, &w_adj, 8, 4, 4, 2, 1);
    let bwd = conv_transpose2d_nchw(&adj_y, &w_adj, None, 4, 4, 4, 2, 1, 0);
    let dot_fwd = inner_product(&fwd.data, &adj_y.data);
    let dot_bwd = inner_product(&adj_x.data, &bwd.data);
    let adjoint_err = fabsf(dot_fwd - dot_bwd);

    // 5. Checkerboard artifact metrics
    let (tv_t3, chk_t3) = checkerboard_artifact_metric(&t3);
    let (tv_r3, chk_r3) = checkerboard_artifact_metric(&r3);

    // Pack quantized outputs and metrics
    let mut q_words = Vec::with_capacity(4096);
    q_words.push(quantize_f32(adjoint_err, 1_000_000.0));
    q_words.push(quantize_f32(tv_t3, 10_000.0));
    q_words.push(quantize_f32(chk_t3, 100_000.0));
    q_words.push(quantize_f32(tv_r3, 10_000.0));
    q_words.push(quantize_f32(chk_r3, 100_000.0));

    for i in (0..t3.data.len()).step_by(11) {
        q_words.push(quantize_f32(t3.data[i], 10_000.0));
        q_words.push(quantize_f32(r3.data[i], 10_000.0));
    }
    for i in (0..bi_half.data.len()).step_by(13) {
        q_words.push(quantize_f32(bi_half.data[i], 10_000.0));
        q_words.push(quantize_f32(bi_align.data[i], 10_000.0));
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(
            q_words.as_ptr() as *const u8,
            q_words.len() * core::mem::size_of::<i32>(),
        )
    };
    xxh64(bytes, seed)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let h0 = run_decoder_pipeline(0x5443_4F4E_5600_0001);
    let h1 = run_decoder_pipeline(0x5443_4F4E_5600_0002);
    h0 ^ h1.rotate_left(23)
}
