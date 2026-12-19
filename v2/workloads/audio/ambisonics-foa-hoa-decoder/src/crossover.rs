use crate::sh::NUM_HOA_CH;

/// 16-channel 4th-order Linkwitz-Riley (LR4) dual-band phase-coherent crossover
/// splitting the Ambisonic soundfield into LF (basic rV) and HF (max-rE) bands.
/// Uses 4 x SIMD128 `f32x4` vectorized biquads across the 16 ACN channels.
pub struct DualBandCrossover16 {
    // Lowpass cascaded Butterworth stages (x2) and Highpass stages (x2)
    lp_b0: f32,
    lp_b1: f32,
    lp_b2: f32,
    hp_b0: f32,
    hp_b1: f32,
    hp_b2: f32,
    a1: f32,
    a2: f32,
    lp_s1: [[f32; 4]; 4],
    lp_s2: [[f32; 4]; 4],
    lp2_s1: [[f32; 4]; 4],
    lp2_s2: [[f32; 4]; 4],
    hp_s1: [[f32; 4]; 4],
    hp_s2: [[f32; 4]; 4],
    hp2_s1: [[f32; 4]; 4],
    hp2_s2: [[f32; 4]; 4],
}

impl DualBandCrossover16 {
    pub fn new(sample_rate: f32, crossover_hz: f32) -> Self {
        let w0 = 2.0 * core::f32::consts::PI * crossover_hz / sample_rate;
        let cos_w0 = libm::cosf(w0);
        let sin_w0 = libm::sinf(w0);
        let alpha = sin_w0 / (2.0 * core::f32::consts::FRAC_1_SQRT_2);
        let a0_inv = 1.0 / (1.0 + alpha);

        let lp_b0 = ((1.0 - cos_w0) * 0.5) * a0_inv;
        let lp_b1 = (1.0 - cos_w0) * a0_inv;
        let lp_b2 = lp_b0;

        let hp_b0 = ((1.0 + cos_w0) * 0.5) * a0_inv;
        let hp_b1 = -(1.0 + cos_w0) * a0_inv;
        let hp_b2 = hp_b0;

        let a1 = (-2.0 * cos_w0) * a0_inv;
        let a2 = (1.0 - alpha) * a0_inv;

        Self {
            lp_b0,
            lp_b1,
            lp_b2,
            hp_b0,
            hp_b1,
            hp_b2,
            a1,
            a2,
            lp_s1: [[0.0; 4]; 4],
            lp_s2: [[0.0; 4]; 4],
            lp2_s1: [[0.0; 4]; 4],
            lp2_s2: [[0.0; 4]; 4],
            hp_s1: [[0.0; 4]; 4],
            hp_s2: [[0.0; 4]; 4],
            hp2_s1: [[0.0; 4]; 4],
            hp2_s2: [[0.0; 4]; 4],
        }
    }

    #[inline]
    fn biquad4(
        x: [f32; 4],
        b0: f32,
        b1: f32,
        b2: f32,
        a1: f32,
        a2: f32,
        s1: &mut [f32; 4],
        s2: &mut [f32; 4],
    ) -> [f32; 4] {
        #[cfg(target_arch = "wasm32")]
        unsafe {
            use core::arch::wasm32::*;
            let vx = v128_load(x.as_ptr() as *const v128);
            let vs1 = v128_load(s1.as_ptr() as *const v128);
            let vs2 = v128_load(s2.as_ptr() as *const v128);

            let vy = f32x4_add(f32x4_mul(f32x4_splat(b0), vx), vs1);
            let ns1 = f32x4_add(
                f32x4_sub(
                    f32x4_mul(f32x4_splat(b1), vx),
                    f32x4_mul(f32x4_splat(a1), vy),
                ),
                vs2,
            );
            let ns2 = f32x4_sub(
                f32x4_mul(f32x4_splat(b2), vx),
                f32x4_mul(f32x4_splat(a2), vy),
            );
            v128_store(s1.as_mut_ptr() as *mut v128, ns1);
            v128_store(s2.as_mut_ptr() as *mut v128, ns2);
            let mut out = [0.0f32; 4];
            v128_store(out.as_mut_ptr() as *mut v128, vy);
            out
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let mut out = [0.0f32; 4];
            for i in 0..4 {
                let y = b0 * x[i] + s1[i];
                s1[i] = b1 * x[i] - a1 * y + s2[i];
                s2[i] = b2 * x[i] - a2 * y;
                out[i] = y;
            }
            out
        }
    }

    /// Splits a 16-channel HOA frame into `(low_band, high_band)`.
    #[inline]
    pub fn split(&mut self, hoa: &[f32; NUM_HOA_CH]) -> ([f32; NUM_HOA_CH], [f32; NUM_HOA_CH]) {
        let mut low = [0.0f32; NUM_HOA_CH];
        let mut high = [0.0f32; NUM_HOA_CH];

        for g in 0..4 {
            let off = g * 4;
            let x = [hoa[off], hoa[off + 1], hoa[off + 2], hoa[off + 3]];

            let l1 = Self::biquad4(
                x,
                self.lp_b0,
                self.lp_b1,
                self.lp_b2,
                self.a1,
                self.a2,
                &mut self.lp_s1[g],
                &mut self.lp_s2[g],
            );
            let l2 = Self::biquad4(
                l1,
                self.lp_b0,
                self.lp_b1,
                self.lp_b2,
                self.a1,
                self.a2,
                &mut self.lp2_s1[g],
                &mut self.lp2_s2[g],
            );

            let h1 = Self::biquad4(
                x,
                self.hp_b0,
                self.hp_b1,
                self.hp_b2,
                self.a1,
                self.a2,
                &mut self.hp_s1[g],
                &mut self.hp_s2[g],
            );
            let h2 = Self::biquad4(
                h1,
                self.hp_b0,
                self.hp_b1,
                self.hp_b2,
                self.a1,
                self.a2,
                &mut self.hp2_s1[g],
                &mut self.hp2_s2[g],
            );

            for lane in 0..4 {
                low[off + lane] = l2[lane];
                high[off + lane] = h2[lane];
            }
        }
        (low, high)
    }
}
