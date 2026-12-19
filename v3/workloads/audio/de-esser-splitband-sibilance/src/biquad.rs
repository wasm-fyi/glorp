use libm::{cosf, powf, sinf, sqrtf};

#[derive(Clone, Copy, Default)]
pub struct Biquad {
    pub b0: f32,
    pub b1: f32,
    pub b2: f32,
    pub a1: f32,
    pub a2: f32,
    pub z1: f32,
    pub z2: f32,
}

impl Biquad {
    #[inline(always)]
    pub fn process(&mut self, x: f32) -> f32 {
        let y = self.b0 * x + self.z1;
        self.z1 = self.b1 * x - self.a1 * y + self.z2;
        self.z2 = self.b2 * x - self.a2 * y;
        y
    }

    pub fn lowpass_bw2(fc: f32, fs: f32) -> Self {
        let w0 = 2.0 * core::f32::consts::PI * fc / fs;
        let cos_w = cosf(w0);
        let sin_w = sinf(w0);
        let alpha = sin_w / sqrtf(2.0);
        let a0 = 1.0 + alpha;
        let b1 = 1.0 - cos_w;
        Self {
            b0: (0.5 * b1) / a0,
            b1: b1 / a0,
            b2: (0.5 * b1) / a0,
            a1: (-2.0 * cos_w) / a0,
            a2: (1.0 - alpha) / a0,
            z1: 0.0,
            z2: 0.0,
        }
    }

    pub fn highpass_bw2(fc: f32, fs: f32) -> Self {
        let w0 = 2.0 * core::f32::consts::PI * fc / fs;
        let cos_w = cosf(w0);
        let sin_w = sinf(w0);
        let alpha = sin_w / sqrtf(2.0);
        let a0 = 1.0 + alpha;
        let b1 = -(1.0 + cos_w);
        Self {
            b0: (0.5 * (1.0 + cos_w)) / a0,
            b1: b1 / a0,
            b2: (0.5 * (1.0 + cos_w)) / a0,
            a1: (-2.0 * cos_w) / a0,
            a2: (1.0 - alpha) / a0,
            z1: 0.0,
            z2: 0.0,
        }
    }

    pub fn bandpass(fc: f32, q: f32, fs: f32) -> Self {
        let w0 = 2.0 * core::f32::consts::PI * fc / fs;
        let cos_w = cosf(w0);
        let sin_w = sinf(w0);
        let alpha = sin_w / (2.0 * q);
        let a0 = 1.0 + alpha;
        Self {
            b0: alpha / a0,
            b1: 0.0,
            b2: -alpha / a0,
            a1: (-2.0 * cos_w) / a0,
            a2: (1.0 - alpha) / a0,
            z1: 0.0,
            z2: 0.0,
        }
    }

    /// Update coefficients in-place for RBJ Audio EQ Cookbook high-shelf filter.
    pub fn set_high_shelf(&mut self, fc: f32, gain_db: f32, slope_s: f32, fs: f32) {
        let a = powf(10.0, gain_db / 40.0);
        let w0 = 2.0 * core::f32::consts::PI * fc / fs;
        let cos_w = cosf(w0);
        let sin_w = sinf(w0);
        let alpha = (sin_w * 0.5) * sqrtf((a + 1.0 / a) * (1.0 / slope_s - 1.0) + 2.0);
        let two_sqrt_a_alpha = 2.0 * sqrtf(a) * alpha;

        let b0 = a * ((a + 1.0) + (a - 1.0) * cos_w + two_sqrt_a_alpha);
        let b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cos_w);
        let b2 = a * ((a + 1.0) + (a - 1.0) * cos_w - two_sqrt_a_alpha);
        let a0 = (a + 1.0) - (a - 1.0) * cos_w + two_sqrt_a_alpha;
        let a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cos_w);
        let a2 = (a + 1.0) - (a - 1.0) * cos_w - two_sqrt_a_alpha;

        let inv_a0 = 1.0 / a0;
        self.b0 = b0 * inv_a0;
        self.b1 = b1 * inv_a0;
        self.b2 = b2 * inv_a0;
        self.a1 = a1 * inv_a0;
        self.a2 = a2 * inv_a0;
    }
}

/// Linkwitz-Riley 4th-order split-band crossover (LP2x2 + HP2x2).
pub struct LinkwitzRiley4 {
    lp1: Biquad,
    lp2: Biquad,
    hp1: Biquad,
    hp2: Biquad,
}

impl LinkwitzRiley4 {
    pub fn new(fc: f32, fs: f32) -> Self {
        Self {
            lp1: Biquad::lowpass_bw2(fc, fs),
            lp2: Biquad::lowpass_bw2(fc, fs),
            hp1: Biquad::highpass_bw2(fc, fs),
            hp2: Biquad::highpass_bw2(fc, fs),
        }
    }

    #[inline(always)]
    pub fn split(&mut self, x: f32) -> (f32, f32) {
        let low = self.lp2.process(self.lp1.process(x));
        let high = self.hp2.process(self.hp1.process(x));
        (low, high)
    }
}
