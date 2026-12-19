pub const WIDTH: usize = 64;
pub const HEIGHT: usize = 128;
pub const PIXELS: usize = WIDTH * HEIGHT;

/// Synthesize a deterministic 64x128 pedestrian-like silhouette and textured background.
/// `variant` varies pose offset, lighting contrast, and background clutter frequencies.
pub fn synthesize_pedestrian_frame(out: &mut [f32; PIXELS], variant: u32) {
    let cx = 32.0f32 + ((variant as i32 - 1) as f32) * 3.5;
    let contrast = 0.75f32 + 0.12 * (variant as f32);
    let freq = 0.22f32 + 0.05 * (variant as f32);

    for y in 0..HEIGHT {
        let fy = y as f32;
        for x in 0..WIDTH {
            let fx = x as f32;

            // Textured diagonal + sinusoidal background clutter
            let bg = 75.0
                + 28.0 * libm::sinf(fx * freq + fy * 0.11 + variant as f32)
                + 18.0 * libm::cosf((fx - fy) * 0.17);

            // Head ellipse centered at (cx, 24)
            let hx = (fx - cx) / 9.0;
            let hy = (fy - 24.0) / 11.0;
            let head_d2 = hx * hx + hy * hy;

            // Torso rounded rectangle / ellipse centered at (cx, 56)
            let tx = (fx - cx) / 14.5;
            let ty = (fy - 56.0) / 24.0;
            let torso_d2 = tx * tx + ty * ty;

            // Left & right legs
            let lx = (fx - (cx - 6.5)) / 5.5;
            let rx = (fx - (cx + 6.5)) / 5.5;
            let leg_y = (fy - 94.0) / 24.0;
            let leg_l_d2 = lx * lx + leg_y * leg_y;
            let leg_r_d2 = rx * rx + leg_y * leg_y;

            // Soft silhouette coverage
            let fg_dist = head_d2.min(torso_d2).min(leg_l_d2).min(leg_r_d2);
            let alpha = if fg_dist < 0.78 {
                1.0
            } else if fg_dist < 1.18 {
                (1.18 - fg_dist) / 0.40
            } else {
                0.0
            };

            // Clothing & shading intensity inside silhouette
            let shading = 165.0
                + 35.0 * ((fx - cx) / 15.0)
                + 22.0 * libm::sinf(fy * 0.25 + fx * 0.08);
            let val = bg * (1.0 - alpha) + shading * contrast * alpha;
            out[y * WIDTH + x] = val.clamp(0.0, 255.0);
        }
    }
}
