use libm::{cosf, logf, sinf, sqrtf};

pub const IMG_W: usize = 64;
pub const IMG_H: usize = 64;
pub const IMG_LEN: usize = IMG_W * IMG_H;
pub const NOISE_SIGMA: f32 = 20.0;

struct SplitMix64 {
    state: u64,
}

impl SplitMix64 {
    fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    #[inline]
    fn next_u64(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    #[inline]
    fn next_unit_f32(&mut self) -> f32 {
        // Strictly in (0, 1] for Box-Muller logf safety
        let v = ((self.next_u64() >> 40) as u32) | 1;
        (v as f32) * (1.0 / 16_777_216.0)
    }
}

/// Synthesizes a 64x64 natural-like grayscale benchmark scene (clean ground truth)
/// featuring smooth shading, Barbara-like repeating stripes (high self-similarity!),
/// sharp architectural edges, concentric rings, and Gaussian blobs, plus an AWGN
/// noisy copy at sigma = 20.0.
pub fn generate_bm3d_scene(seed: u64) -> (Vec<f32>, Vec<f32>) {
    let mut clean = vec![0.0f32; IMG_LEN];
    let mut noisy = vec![0.0f32; IMG_LEN];

    for y in 0..IMG_H {
        let fy = y as f32;
        for x in 0..IMG_W {
            let fx = x as f32;
            // Smooth sky/background gradient
            let mut val = 55.0 + 1.35 * fx + 0.85 * fy;

            // Repeating Barbara-style diagonal cloth stripes (ideal for BM3D non-local self-similarity!)
            if (6..34).contains(&x) && (8..40).contains(&y) {
                let phase = (fx * 0.72 + fy * 0.54) * 1.15;
                val = 148.0 + 46.0 * sinf(phase) + 14.0 * cosf(fx * 0.25 - fy * 0.35);
            }

            // Sharp architectural frame with bright interior & dark border
            if (38..58).contains(&x) && (6..30).contains(&y) {
                if (41..55).contains(&x) && (9..27).contains(&y) {
                    val = 212.0 - 0.8 * (y as f32 - 9.0);
                } else {
                    val = 36.0;
                }
            }

            // Concentric circular wave / zone plate region in lower-right
            let dx = fx - 46.0;
            let dy = fy - 46.0;
            let r2 = dx * dx + dy * dy;
            if r2 < 169.0 {
                let r = sqrtf(r2);
                val = 128.0 + 68.0 * cosf(r * 0.85);
            }

            // Repeating vertical pillar texture in lower-left
            if (6..30).contains(&x) && (44..58).contains(&y) {
                let pillar = if ((x - 6) % 6) < 3 { 196.0 } else { 62.0 };
                val = pillar + 0.5 * (y as f32 - 44.0);
            }

            clean[y * IMG_W + x] = val.clamp(0.0, 255.0);
        }
    }

    // Deterministic Box-Muller AWGN (sigma = NOISE_SIGMA)
    let mut rng = SplitMix64::new(seed);
    let mut i = 0usize;
    while i < IMG_LEN {
        let u1 = rng.next_unit_f32();
        let u2 = rng.next_unit_f32();
        let mag = NOISE_SIGMA * sqrtf(-2.0 * logf(u1));
        let theta = 2.0 * core::f32::consts::PI * u2;
        let z0 = mag * cosf(theta);
        let z1 = mag * sinf(theta);

        noisy[i] = (clean[i] + z0).clamp(0.0, 255.0);
        if i + 1 < IMG_LEN {
            noisy[i + 1] = (clean[i + 1] + z1).clamp(0.0, 255.0);
        }
        i += 2;
    }

    (clean, noisy)
}
