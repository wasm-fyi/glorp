pub const W: usize = 96;
pub const H: usize = 96;
pub const PIXELS: usize = W * H;

#[derive(Copy, Clone)]
#[repr(C, align(16))]
pub struct RgbaF32 {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

impl RgbaF32 {
    pub const ZERO: Self = Self { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
}

#[inline(always)]
fn clamp01(x: f32) -> f32 {
    if x < 0.0 { 0.0 } else if x > 1.0 { 1.0 } else { x }
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

/// Generates approximate zero-mean unit-variance Gaussian noise via Irwin-Hall (sum of 4 uniforms).
#[inline(always)]
fn irwin_hall_unit(state: &mut u64) -> f32 {
    let mut sum = 0.0f32;
    for _ in 0..4 {
        let u = ((splitmix64(state) >> 40) as f32) * (1.0 / 16777216.0);
        sum += u;
    }
    // sum in [0, 4], mean = 2.0, var = 4/12 = 1/3 -> scale by sqrt(3) = 1.7320508
    (sum - 2.0) * 1.7320508
}

pub fn synthesize_clean_and_noisy(
    scene_id: u32,
    sigma: f32,
    clean: &mut [RgbaF32; PIXELS],
    noisy: &mut [RgbaF32; PIXELS],
) {
    let mut rng = 0x517cc1b727220a95u64 ^ ((scene_id as u64).wrapping_mul(0x9e3779b97f4a7c15));

    for y in 0..H {
        let fy = (y as f32 + 0.5) / (H as f32);
        for x in 0..W {
            let fx = (x as f32 + 0.5) / (W as f32);

            let (mut r, mut g, mut b) = if scene_id == 0 {
                // Sharp geometric shapes + repeating stripes (ideal for non-local patch matching)
                let base_r = 0.18 + 0.52 * fx;
                let base_g = 0.22 + 0.45 * fy;
                let base_b = 0.35 + 0.35 * (1.0 - fx);

                let stripe = if ((x + y) / 6) % 2 == 0 { 0.12 } else { -0.08 };
                let dx = fx - 0.34;
                let dy = fy - 0.38;
                let in_circle = (dx * dx + dy * dy) < (0.20 * 0.20);
                let in_rect = fx > 0.56 && fx < 0.84 && fy > 0.46 && fy < 0.82;
                let inner_chk = (((x >> 2) ^ (y >> 2)) & 1) != 0;

                if in_circle {
                    (0.86, 0.32, 0.22)
                } else if in_rect {
                    if inner_chk { (0.88, 0.84, 0.28) } else { (0.22, 0.36, 0.72) }
                } else {
                    (clamp01(base_r + stripe), clamp01(base_g + stripe), clamp01(base_b + stripe))
                }
            } else {
                // Concentric periodic rings + brick pattern
                let dx = fx - 0.5;
                let dy = fy - 0.5;
                let dist = dx * dx + dy * dy;
                let ring = ((dist * 180.0) as i32) & 1;
                let row = y / 8;
                let shift = if (row & 1) != 0 { 6 } else { 0 };
                let mortar = (y % 8 == 0) || ((x + shift) % 12 == 0);
                if mortar {
                    (0.75, 0.74, 0.70)
                } else if ring != 0 {
                    (0.68, 0.28, 0.20)
                } else {
                    (0.24, 0.52, 0.64)
                }
            };

            r = clamp01(r);
            g = clamp01(g);
            b = clamp01(b);

            let idx = y * W + x;
            clean[idx] = RgbaF32 { r, g, b, a: 1.0 };

            let nr = clamp01(r + sigma * irwin_hall_unit(&mut rng));
            let ng = clamp01(g + sigma * irwin_hall_unit(&mut rng));
            let nb = clamp01(b + sigma * irwin_hall_unit(&mut rng));
            noisy[idx] = RgbaF32 { r: nr, g: ng, b: nb, a: 1.0 };
        }
    }
}
