use libm::{atan2f, expf, log10f, powf, sqrtf};

pub const INV_SQRT2: f32 = 0.7071067811865475;

#[derive(Clone, Copy)]
pub struct MsMatrixParams {
    /// Width multiplier: 0.0 = mono, 1.0 = original stereo, 2.0 = ultra-wide
    pub width: f32,
    /// Mid channel trim in dB
    pub mid_gain_db: f32,
    /// Side channel trim in dB
    pub side_gain_db: f32,
    /// Stereo balance pan in [-1.0, 1.0]
    pub pan: f32,
}

pub struct MsCorrelationMeter {
    alpha: f32,
    p_lr: f32,
    p_ll: f32,
    p_rr: f32,
    p_mm: f32,
    p_ss: f32,
}

impl MsCorrelationMeter {
    pub fn new(tau_ms: f32, sample_rate: f32) -> Self {
        let tau_samples = (tau_ms * 0.001) * sample_rate;
        let alpha = if tau_samples > 1.0 {
            expf(-1.0 / tau_samples)
        } else {
            0.0
        };
        Self {
            alpha,
            p_lr: 0.0,
            p_ll: 0.0,
            p_rr: 0.0,
            p_mm: 0.0,
            p_ss: 0.0,
        }
    }

    pub fn reset(&mut self) {
        self.p_lr = 0.0;
        self.p_ll = 0.0;
        self.p_rr = 0.0;
        self.p_mm = 0.0;
        self.p_ss = 0.0;
    }

    #[inline]
    pub fn update(&mut self, l: f32, r: f32) {
        let b = 1.0 - self.alpha;
        self.p_lr = self.alpha * self.p_lr + b * (l * r);
        self.p_ll = self.alpha * self.p_ll + b * (l * l);
        self.p_rr = self.alpha * self.p_rr + b * (r * r);

        let m = INV_SQRT2 * (l + r);
        let s = INV_SQRT2 * (l - r);
        self.p_mm = self.alpha * self.p_mm + b * (m * m);
        self.p_ss = self.alpha * self.p_ss + b * (s * s);
    }

    /// Returns Pearson phase correlation r in [-1.0, +1.0].
    pub fn correlation(&self) -> f32 {
        let denom = sqrtf(self.p_ll * self.p_rr + 1e-18);
        let r = self.p_lr / denom;
        if r > 1.0 {
            1.0
        } else if r < -1.0 {
            -1.0
        } else {
            r
        }
    }

    /// Returns Side-to-Mid power ratio in dB.
    pub fn side_to_mid_db(&self) -> f32 {
        10.0 * log10f((self.p_ss + 1e-12) / (self.p_mm + 1e-12))
    }

    /// Returns goniometer energy angle in radians (pi/4 = pure L/R balanced mono, 3pi/4 = out-of-phase).
    pub fn goniometer_angle(&self) -> f32 {
        atan2f(sqrtf(self.p_ss + 1e-18), sqrtf(self.p_mm + 1e-18))
    }
}

#[inline]
fn db_to_lin(db: f32) -> f32 {
    powf(10.0, db * 0.05)
}

/// Processes a stereo frame pair in-place through M/S encode -> trim/width -> decode,
/// updating both input and output correlation meters.
pub fn process_stereo_block(
    left: &mut [f32],
    right: &mut [f32],
    params: MsMatrixParams,
    in_meter: &mut MsCorrelationMeter,
    out_meter: &mut MsCorrelationMeter,
) {
    let mid_gain = db_to_lin(params.mid_gain_db);
    let side_gain = db_to_lin(params.side_gain_db) * params.width;
    let pan_l = if params.pan > 0.0 { 1.0 - params.pan } else { 1.0 };
    let pan_r = if params.pan < 0.0 { 1.0 + params.pan } else { 1.0 };

    let len = if left.len() < right.len() {
        left.len()
    } else {
        right.len()
    };

    let mut i = 0;
    while i < len {
        let l_in = left[i] * pan_l;
        let r_in = right[i] * pan_r;
        in_meter.update(l_in, r_in);

        // Orthonormal M/S encode (preserves total L^2 + R^2 = M^2 + S^2 energy)
        let m = INV_SQRT2 * (l_in + r_in) * mid_gain;
        let s = INV_SQRT2 * (l_in - r_in) * side_gain;

        // Orthonormal M/S decode
        let l_out = INV_SQRT2 * (m + s);
        let r_out = INV_SQRT2 * (m - s);

        left[i] = l_out;
        right[i] = r_out;
        out_meter.update(l_out, r_out);
        i += 1;
    }
}
