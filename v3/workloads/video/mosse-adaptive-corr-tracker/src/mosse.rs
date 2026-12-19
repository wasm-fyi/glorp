use crate::fft2d::{mosse_ema_update_relaxed, normalize_and_window_relaxed, Fft2D, AREA, N};
use crate::scene::{VIDEO_H, VIDEO_W};
use libm::{cosf, expf, logf, sinf, sqrtf};
use num_complex::Complex;

extern "C" {
    fn mosse_scan_peak_psr_hinted(resp_ptr: *const f32) -> i32;
}

pub struct MosseTracker {
    pub cx: f32,
    pub cy: f32,
    pub eta: f32,
    pub reg_eps: f32,
    pub hann: [f32; AREA],
    pub g_hat: [Complex<f32>; AREA],
    pub a_num: [Complex<f32>; AREA],
    pub b_den: [f32; AREA],
    pub resp_real: [f32; AREA],
}

fn build_hann_2d() -> [f32; AREA] {
    let two_pi = 2.0 * core::f32::consts::PI;
    let mut w1d = [0.0f32; N];
    for i in 0..N {
        w1d[i] = 0.5 * (1.0 - cosf(two_pi * (i as f32) / ((N - 1) as f32)));
    }
    let mut out = [0.0f32; AREA];
    for y in 0..N {
        for x in 0..N {
            out[y * N + x] = w1d[y] * w1d[x];
        }
    }
    out
}

fn sample_affine_patch(
    frame: &[f32],
    cx: f32,
    cy: f32,
    angle: f32,
    scale: f32,
    out: &mut [f32; AREA],
) -> (f32, f32) {
    let ca = cosf(angle) / scale;
    let sa = sinf(angle) / scale;
    let half = (N as f32) * 0.5;

    let mut sum = 0.0f32;
    for py in 0..N {
        let dy = (py as f32) + 0.5 - half;
        for px in 0..N {
            let dx = (px as f32) + 0.5 - half;
            let sx = (cx + ca * dx - sa * dy).clamp(0.0, (VIDEO_W - 1) as f32);
            let sy = (cy + sa * dx + ca * dy).clamp(0.0, (VIDEO_H - 1) as f32);

            let x0 = sx as usize;
            let y0 = sy as usize;
            let x1 = (x0 + 1).min(VIDEO_W - 1);
            let y1 = (y0 + 1).min(VIDEO_H - 1);
            let fx = sx - (x0 as f32);
            let fy = sy - (y0 as f32);

            let v00 = frame[y0 * VIDEO_W + x0];
            let v10 = frame[y0 * VIDEO_W + x1];
            let v01 = frame[y1 * VIDEO_W + x0];
            let v11 = frame[y1 * VIDEO_W + x1];
            let val = (v00 + fx * (v10 - v00)) * (1.0 - fy) + (v01 + fx * (v11 - v01)) * fy;
            let lv = logf(1.0 + val);
            out[py * N + px] = lv;
            sum += lv;
        }
    }

    let mean = sum / (AREA as f32);
    let mut sq = 0.0f32;
    for i in 0..AREA {
        let d = out[i] - mean;
        sq += d * d;
    }
    let norm = sqrtf(sq + 1e-6);
    (mean, 1.0 / norm)
}

impl MosseTracker {
    pub fn init(fft: &mut Fft2D, frame0: &[f32], cx: f32, cy: f32) -> Self {
        let hann = build_hann_2d();
        let mut g_hat = [Complex::new(0.0, 0.0); AREA];
        let sigma = 2.2f32;
        let inv_2s2 = -0.5 / (sigma * sigma);
        for y in 0..N {
            let dy = if y <= N / 2 { y as f32 } else { (y as f32) - (N as f32) };
            for x in 0..N {
                let dx = if x <= N / 2 { x as f32 } else { (x as f32) - (N as f32) };
                g_hat[y * N + x] = Complex::new(expf((dx * dx + dy * dy) * inv_2s2), 0.0);
            }
        }
        fft.forward_2d(&mut g_hat);

        let mut a_num = [Complex::new(0.0, 0.0); AREA];
        let mut b_den = [1e-4f32; AREA];

        // Bolme et al. 2010: initialize A_0, B_0 over 8 affine-warped training patches
        let warps: [(f32, f32); 8] = [
            (0.0, 1.0),
            (-0.08, 0.96),
            (0.08, 1.04),
            (-0.05, 1.03),
            (0.05, 0.97),
            (-0.11, 1.0),
            (0.11, 1.0),
            (0.0, 0.94),
        ];

        let mut raw_patch = [0.0f32; AREA];
        let mut f_hat = [Complex::new(0.0, 0.0); AREA];
        for &(ang, sc) in &warps {
            let (mean, inv_norm) = sample_affine_patch(frame0, cx, cy, ang, sc, &mut raw_patch);
            normalize_and_window_relaxed(&raw_patch, &hann, mean, inv_norm, &mut f_hat);
            fft.forward_2d(&mut f_hat);
            for i in 0..AREA {
                let f = f_hat[i];
                let g = g_hat[i];
                a_num[i].re += g.re * f.re + g.im * f.im;
                a_num[i].im += g.im * f.re - g.re * f.im;
                b_den[i] += f.re * f.re + f.im * f.im;
            }
        }

        Self {
            cx,
            cy,
            eta: 0.125,
            reg_eps: 1e-4,
            hann,
            g_hat,
            a_num,
            b_den,
            resp_real: [0.0; AREA],
        }
    }

    pub fn update(&mut self, fft: &mut Fft2D, frame: &[f32]) -> (f32, f32, f32) {
        let mut raw_patch = [0.0f32; AREA];
        let mut f_hat = [Complex::new(0.0, 0.0); AREA];
        let (mean, inv_norm) = sample_affine_patch(frame, self.cx, self.cy, 0.0, 1.0, &mut raw_patch);
        normalize_and_window_relaxed(&raw_patch, &self.hann, mean, inv_norm, &mut f_hat);
        fft.forward_2d(&mut f_hat);

        // Correlation response in Fourier domain: R_hat = (A / (B + eps)) * F
        let mut r_hat = [Complex::new(0.0, 0.0); AREA];
        for i in 0..AREA {
            let denom = self.b_den[i] + self.reg_eps;
            let h = Complex::new(self.a_num[i].re / denom, self.a_num[i].im / denom);
            r_hat[i] = h * f_hat[i];
        }
        fft.inverse_2d_real(&mut r_hat, &mut self.resp_real);

        let packed = unsafe { mosse_scan_peak_psr_hinted(self.resp_real.as_ptr()) };
        let peak_idx = (packed & 0xFFFF) as usize;
        let psr = ((packed >> 16) as f32) / 1000.0;

        let py = peak_idx / N;
        let px = peak_idx % N;
        let xm = (px + N - 1) % N;
        let xp = (px + 1) % N;
        let ym = (py + N - 1) % N;
        let yp = (py + 1) % N;

        let peak_v = self.resp_real[peak_idx];
        let sub_x = subpixel_parabolic(self.resp_real[py * N + xm], peak_v, self.resp_real[py * N + xp]);
        let sub_y = subpixel_parabolic(self.resp_real[ym * N + px], peak_v, self.resp_real[yp * N + px]);

        let dx = if px <= N / 2 { px as f32 } else { (px as f32) - (N as f32) } + sub_x;
        let dy = if py <= N / 2 { py as f32 } else { (py as f32) - (N as f32) } + sub_y;

        self.cx = (self.cx + dx).clamp(8.0, (VIDEO_W - 8) as f32);
        self.cy = (self.cy + dy).clamp(8.0, (VIDEO_H - 8) as f32);

        // Occlusion-gated online adaptation: update filter only when PSR indicates crisp match
        if psr > 6.5 {
            let (m2, inv_n2) = sample_affine_patch(frame, self.cx, self.cy, 0.0, 1.0, &mut raw_patch);
            normalize_and_window_relaxed(&raw_patch, &self.hann, m2, inv_n2, &mut f_hat);
            fft.forward_2d(&mut f_hat);
            mosse_ema_update_relaxed(&mut self.a_num, &mut self.b_den, &self.g_hat, &f_hat, self.eta);
        }

        (self.cx, self.cy, psr)
    }
}

fn subpixel_parabolic(l: f32, c: f32, r: f32) -> f32 {
    let denom = 2.0 * c - l - r;
    if denom <= 1e-6 {
        return 0.0;
    }
    (0.5 * (r - l) / denom).clamp(-0.5, 0.5)
}
