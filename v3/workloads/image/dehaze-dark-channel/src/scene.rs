use libm::{cosf, expf, log10f, sinf};

pub const W: usize = 80;
pub const H: usize = 80;
pub const N_PX: usize = W * H;

pub struct RgbPlane {
    pub r: Vec<f32>,
    pub g: Vec<f32>,
    pub b: Vec<f32>,
}

impl RgbPlane {
    pub fn zeros() -> Self {
        Self {
            r: vec![0.0; N_PX],
            g: vec![0.0; N_PX],
            b: vec![0.0; N_PX],
        }
    }
}

/// Synthesizes a haze-free outdoor scene (sky, distant mountains, foreground structures, foliage)
/// and applies Koschmieder's physical atmospheric scattering model:
///   I(x) = J(x) * t(x) + A * (1 - t(x)),  t(x) = exp(-beta * d(x))
pub fn synthesize_hazy_scene() -> (RgbPlane, RgbPlane, [f32; 3]) {
    let mut clean = RgbPlane::zeros();
    let mut hazy = RgbPlane::zeros();
    let airlight = [0.92f32, 0.94f32, 0.96f32];
    let beta = 1.45f32;

    for y in 0..H {
        let fy = (y as f32) / (H as f32);
        for x in 0..W {
            let fx = (x as f32) / (W as f32);
            let p = y * W + x;

            // Depth map d(x, y): sky is far (d=1.4), horizon/mountains (d=0.9), foreground buildings/trees (d=0.25..0.55)
            let horizon = 0.36 + 0.08 * sinf(fx * 7.0) + 0.03 * cosf(fx * 17.0);
            let mut depth: f32;
            let mut r: f32;
            let mut g: f32;
            let mut b: f32;

            if fy < horizon {
                // Bright atmospheric sky
                depth = 1.45;
                r = 0.42 + 0.25 * (1.0 - fy);
                g = 0.62 + 0.22 * (1.0 - fy);
                b = 0.88 + 0.08 * (1.0 - fy);
            } else {
                // Layered landscape + saturated dark-channel objects
                depth = 1.05 - 0.80 * ((fy - horizon) / (1.0 - horizon));
                r = 0.16 + 0.14 * sinf(fx * 18.0 + fy * 12.0).abs();
                g = 0.38 + 0.20 * cosf(fx * 11.0 - fy * 9.0).abs();
                b = 0.12 + 0.10 * sinf(fx * 23.0).abs();

                // Foreground red/orange building block (very low blue channel -> strong dark channel!)
                if x >= 12 && x < 34 && y >= 40 && y < 74 {
                    depth = 0.28;
                    r = 0.72 + 0.08 * sinf((x as f32) * 0.8);
                    g = 0.22 + 0.05 * cosf((y as f32) * 0.8);
                    b = 0.06;
                }
                // Foreground dark pine cluster
                if x >= 48 && x < 72 && y >= 44 && y < 76 {
                    depth = 0.35;
                    r = 0.05;
                    g = 0.36 + 0.14 * sinf((x as f32) * 1.1 + (y as f32) * 0.7).abs();
                    b = 0.07;
                }
            }

            r = r.clamp(0.02, 0.98);
            g = g.clamp(0.02, 0.98);
            b = b.clamp(0.02, 0.98);

            let t = expf(-beta * depth).clamp(0.08, 1.0);
            clean.r[p] = r;
            clean.g[p] = g;
            clean.b[p] = b;

            hazy.r[p] = (r * t + airlight[0] * (1.0 - t)).clamp(0.0, 1.0);
            hazy.g[p] = (g * t + airlight[1] * (1.0 - t)).clamp(0.0, 1.0);
            hazy.b[p] = (b * t + airlight[2] * (1.0 - t)).clamp(0.0, 1.0);
        }
    }

    (clean, hazy, airlight)
}

pub fn compute_psnr(a: &RgbPlane, b: &RgbPlane) -> f32 {
    let mut sse = 0.0f64;
    for i in 0..N_PX {
        let dr = (a.r[i] - b.r[i]) as f64;
        let dg = (a.g[i] - b.g[i]) as f64;
        let db = (a.b[i] - b.b[i]) as f64;
        sse += dr * dr + dg * dg + db * db;
    }
    let mse = (sse / ((3 * N_PX) as f64)) as f32;
    if mse <= 1.0e-10 {
        99.0
    } else {
        10.0 * log10f(1.0 / mse)
    }
}
