use libm::{cosf, sinf, sqrtf};

pub const VIDEO_W: usize = 240;
pub const VIDEO_H: usize = 180;
pub const VIDEO_PIXELS: usize = VIDEO_W * VIDEO_H;
pub const NUM_FRAMES: usize = 28;

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

pub fn synth_frame(frame_idx: usize, out: &mut [f32; VIDEO_PIXELS]) -> ((f32, f32), (f32, f32)) {
    let t = frame_idx as f32;
    let mut rng = 0x243f6a8885a308d3u64 ^ ((frame_idx as u64).wrapping_mul(0x9e3779b97f4a7c15));

    // Target 1: steady diagonal motion across textured clutter
    let cx1 = 56.0 + t * 4.2;
    let cy1 = 48.0 + t * 2.4;

    // Target 2: figure-eight oscillation with brief partial occlusion in frames 15..17
    let cx2 = 172.0 - t * 3.2;
    let cy2 = 114.0 + 22.0 * sinf(t * 0.31);

    // Subtle global illumination modulation (tests log-normalization)
    let illum = 1.0 + 0.12 * sinf(t * 0.22);

    for y in 0..VIDEO_H {
        let fy = y as f32;
        for x in 0..VIDEO_W {
            let fx = x as f32;
            let bg = 72.0
                + 20.0 * sinf(fx * 0.08) * cosf(fy * 0.09)
                + 11.0 * cosf((fx + fy) * 0.13)
                + 0.14 * fx;
            let mut luma = bg;

            // Target 1: bullseye + high-contrast crosshatch (36x36)
            let dx1 = fx - cx1;
            let dy1 = fy - cy1;
            if dx1.abs() <= 18.0 && dy1.abs() <= 18.0 {
                let r = sqrtf(dx1 * dx1 + dy1 * dy1);
                let pat = 78.0 * cosf(r * 0.65) + 34.0 * sinf(dx1 * 0.7) * cosf(dy1 * 0.7);
                luma = 140.0 + pat;
            }

            // Target 2: oriented Gabor-like blob (34x34)
            let dx2 = fx - cx2;
            let dy2 = fy - cy2;
            if dx2.abs() <= 17.0 && dy2.abs() <= 17.0 {
                let pat = 80.0 * sinf((dx2 * 0.75 - dy2 * 0.55) * 0.8) + 25.0 * cosf(dy2 * 0.5);
                luma = 136.0 + pat;
            }

            // Static foreground occluder crossing target 2 during frames 15..17
            if (15..=17).contains(&frame_idx) && (116..=126).contains(&x) && (86..148).contains(&y) {
                luma = 45.0 + 4.0 * sinf(fy * 0.3);
            }

            let noise = (((splitmix64(&mut rng) >> 42) as f32) / 4194304.0 - 0.5) * 5.0;
            let val = (luma * illum + noise).clamp(0.0, 255.0);
            out[y * VIDEO_W + x] = val;
        }
    }

    ((cx1, cy1), (cx2, cy2))
}
