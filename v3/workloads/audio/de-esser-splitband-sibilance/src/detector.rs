use crate::biquad::Biquad;
use core::arch::wasm32::*;
use libm::{expf, log10f, powf, sqrtf};
use smallvec::SmallVec;

pub struct SidechainDetector {
    bp1: Biquad,
    bp2: Biquad,
    lp_full: Biquad,
    env_sib: f32,
    env_full: f32,
    att_coef: f32,
    rel_coef: f32,
    thresh_db: f32,
    ratio: f32,
    knee_db: f32,
    max_atten_db: f32,
    recent_gr: SmallVec<[f32; 16]>,
}

impl SidechainDetector {
    pub fn new(fs: f32) -> Self {
        Self {
            // 4th-order bandpass tuned to 5-9 kHz vocal sibilance band (center ~6.7 kHz)
            bp1: Biquad::bandpass(6700.0, 1.55, fs),
            bp2: Biquad::bandpass(6700.0, 1.55, fs),
            lp_full: Biquad::lowpass_bw2(3200.0, fs),
            env_sib: 1e-6,
            env_full: 1e-6,
            att_coef: expf(-1.0 / (0.00045 * fs)),
            rel_coef: expf(-1.0 / (0.028 * fs)),
            thresh_db: -20.0,
            ratio: 4.5,
            knee_db: 6.0,
            max_atten_db: -14.0,
            recent_gr: SmallVec::new(),
        }
    }

    /// Analyze sidechain sample and return dynamic gain reduction in dB (<= 0.0).
    #[inline(always)]
    pub fn step(&mut self, x: f32) -> f32 {
        let sib = self.bp2.process(self.bp1.process(x));
        let body = self.lp_full.process(x);

        let sib_sq = sib * sib;
        let body_sq = body * body;

        let c_sib = if sib_sq > self.env_sib {
            self.att_coef
        } else {
            self.rel_coef
        };
        self.env_sib = c_sib * self.env_sib + (1.0 - c_sib) * sib_sq;

        let c_body = if body_sq > self.env_full {
            self.att_coef
        } else {
            self.rel_coef
        };
        self.env_full = c_body * self.env_full + (1.0 - c_body) * body_sq;

        let rms_sib = sqrtf(self.env_sib + 1e-12);
        let rms_body = sqrtf(self.env_full + 1e-12);

        // Spectral sibilance ratio check prevents dulling balanced bright transients
        let sib_db = 20.0 * log10f(rms_sib + 1e-6);
        let body_db = 20.0 * log10f(rms_body + 1e-6);
        let excess_ratio_db = sib_db - (body_db - 4.0);
        let ratio_gate = if excess_ratio_db > 0.0 {
            1.0
        } else if excess_ratio_db > -6.0 {
            (excess_ratio_db + 6.0) / 6.0
        } else {
            0.0
        };

        let over_db = sib_db - self.thresh_db;
        let half_knee = 0.5 * self.knee_db;
        let raw_gr = if over_db <= -half_knee {
            0.0
        } else if over_db < half_knee {
            let t = over_db + half_knee;
            ((1.0 / self.ratio - 1.0) * (t * t)) / (2.0 * self.knee_db)
        } else {
            (1.0 / self.ratio - 1.0) * over_db
        };

        let mut gr_db = raw_gr * ratio_gate;
        if gr_db < self.max_atten_db {
            gr_db = self.max_atten_db;
        }
        gr_db
    }

    pub fn push_block_gr(&mut self, gr_db: f32) {
        if self.recent_gr.len() >= 16 {
            self.recent_gr.remove(0);
        }
        self.recent_gr.push(gr_db);
    }

    pub fn smoothed_gr_lin(&self) -> f32 {
        if self.recent_gr.is_empty() {
            return 1.0;
        }
        let mut sum = 0.0;
        for &g in &self.recent_gr {
            sum += g;
        }
        let mean_db = sum / (self.recent_gr.len() as f32);
        powf(10.0, mean_db / 20.0)
    }
}

/// Wasm 3.0 relaxed-simd 4-sample split-band recombiner & soft limiter:
///   out = clamp(low + high * sib_gain, -0.995, 0.995)
#[inline(never)]
pub fn recombine_splitband_relaxed(
    low: &[f32],
    high: &[f32],
    gains: &[f32],
    out: &mut [f32],
) {
    let n = out.len();
    let v_lo = f32x4_splat(-0.995);
    let v_hi = f32x4_splat(0.995);

    let mut i = 0;
    while i + 4 <= n {
        unsafe {
            let vl = v128_load(low.as_ptr().add(i) as *const v128);
            let vh = v128_load(high.as_ptr().add(i) as *const v128);
            let vg = v128_load(gains.as_ptr().add(i) as *const v128);
            let mixed = f32x4_relaxed_madd(vh, vg, vl);
            let clamped = f32x4_relaxed_min(v_hi, f32x4_relaxed_max(v_lo, mixed));
            v128_store(out.as_mut_ptr().add(i) as *mut v128, clamped);
        }
        i += 4;
    }
}
