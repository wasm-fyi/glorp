use core::arch::wasm32::*;

/// Rational Pade approximation of tanh(x) in 4-lane f32x4 SIMD:
/// tanh(x) ~= x * (27 + x^2) / (27 + 9*x^2), clamped to [-3, 3] for monotonicity.
#[inline(always)]
pub unsafe fn tanh_f32x4(x: v128) -> v128 {
    let lo = f32x4_splat(-3.0);
    let hi = f32x4_splat(3.0);
    let xc = f32x4_min(f32x4_max(x, lo), hi);
    let x2 = f32x4_mul(xc, xc);
    let c27 = f32x4_splat(27.0);
    let c9 = f32x4_splat(9.0);
    let num = f32x4_mul(xc, f32x4_add(c27, x2));
    let den = f32x4_add(c27, f32x4_mul(c9, x2));
    f32x4_div(num, den)
}

/// 4-voice parallel Huovilainen 4-pole nonlinear Moog ladder filter with
/// 2x oversampling, thermal tanh saturation stages, and zero-delay feedback (ZDF).
#[repr(align(16))]
pub struct MoogLadderQuad {
    /// Trapezoidal integrator states for poles 0..3 across 4 SIMD voices
    pub s: [v128; 4],
    /// Nonlinear tanh stage outputs from previous half-step
    pub t_stage: [v128; 4],
    /// Base sample rate (Hz)
    pub sample_rate: f32,
    /// Prewarped 1-pole TPT coefficient g = tan(pi * fc / (2 * fs))
    pub g: v128,
    /// Resonance feedback gain k in [0.0, 4.05]
    pub k: v128,
    /// Thermal drive / saturation gain
    pub drive: v128,
}

impl MoogLadderQuad {
    pub unsafe fn new(sample_rate: f32) -> Self {
        let z = f32x4_splat(0.0);
        Self {
            s: [z; 4],
            t_stage: [z; 4],
            sample_rate,
            g: f32x4_splat(0.1),
            k: f32x4_splat(0.0),
            drive: f32x4_splat(1.0),
        }
    }

    pub unsafe fn reset(&mut self) {
        let z = f32x4_splat(0.0);
        self.s = [z; 4];
        self.t_stage = [z; 4];
    }

    /// Tune independent cutoff frequencies (Hz) and resonance across 4 voices.
    pub unsafe fn set_params(&mut self, fc_hz: [f32; 4], res: [f32; 4], drive: [f32; 4]) {
        let fs2 = 2.0 * self.sample_rate;
        let max_fc = self.sample_rate * 0.45;
        let mut g_arr = [0.0f32; 4];
        let mut k_arr = [0.0f32; 4];
        for i in 0..4 {
            let fc = if fc_hz[i] < 20.0 {
                20.0
            } else if fc_hz[i] > max_fc {
                max_fc
            } else {
                fc_hz[i]
            };
            // Bilinear / TPT prewarped cutoff at 2x oversampled rate
            let w = core::f32::consts::PI * fc / fs2;
            g_arr[i] = libm::tanf(w);
            // Huovilainen frequency-dependent thermal resonance compensation
            let fc_norm = fc / self.sample_rate;
            let acr = 1.8730 * fc_norm * fc_norm * fc_norm
                + 0.4955 * fc_norm * fc_norm
                - 0.6490 * fc_norm
                + 0.9988;
            k_arr[i] = 4.0 * res[i] * acr;
        }
        self.g = f32x4(g_arr[0], g_arr[1], g_arr[2], g_arr[3]);
        self.k = f32x4(k_arr[0], k_arr[1], k_arr[2], k_arr[3]);
        self.drive = f32x4(drive[0], drive[1], drive[2], drive[3]);
    }

    /// Execute one 2x-oversampled half-step using ZDF closed-form feedback solution
    /// followed by nonlinear Huovilainen tanh transistor-ladder stage updates.
    #[inline(always)]
    unsafe fn tick_half_sample(&mut self, input: v128) -> v128 {
        let one = f32x4_splat(1.0);
        let half = f32x4_splat(0.5);

        let g = self.g;
        let big_g = f32x4_div(g, f32x4_add(one, g));
        let g2 = f32x4_mul(big_g, big_g);
        let g3 = f32x4_mul(g2, big_g);
        let g4 = f32x4_mul(g2, g2);

        // Zero-delay feedback state sum S = G^3*s0 + G^2*s1 + G*s2 + s3
        let s_sum = f32x4_add(
            f32x4_add(f32x4_mul(g3, self.s[0]), f32x4_mul(g2, self.s[1])),
            f32x4_add(f32x4_mul(big_g, self.s[2]), self.s[3]),
        );

        // Passband bass compensation + ZDF feedback solve: u = (drive*x - k*S) / (1 + k*G^4)
        let x_driven = f32x4_mul(input, self.drive);
        let comp_in = f32x4_add(x_driven, f32x4_mul(half, f32x4_mul(self.k, x_driven)));
        let num = f32x4_sub(comp_in, f32x4_mul(self.k, s_sum));
        let den = f32x4_add(one, f32x4_mul(self.k, g4));
        let u = tanh_f32x4(f32x4_div(num, den));

        // 4 cascaded nonlinear 1-pole TPT transistor stages
        let mut sig = u;
        for idx in 0..4 {
            let v = f32x4_mul(big_g, f32x4_sub(sig, self.s[idx]));
            let y = tanh_f32x4(f32x4_add(v, self.s[idx]));
            self.s[idx] = f32x4_add(y, v);
            self.t_stage[idx] = y;
            sig = y;
        }
        sig
    }

    /// Process one base-rate sample across 4 voices (2x oversampled with linear interpolation).
    #[inline(always)]
    pub unsafe fn process_quad(&mut self, prev_x: v128, curr_x: v128) -> v128 {
        let mid = f32x4_mul(f32x4_add(prev_x, curr_x), f32x4_splat(0.5));
        let y0 = self.tick_half_sample(mid);
        let y1 = self.tick_half_sample(curr_x);
        f32x4_mul(f32x4_add(y0, y1), f32x4_splat(0.5))
    }
}
