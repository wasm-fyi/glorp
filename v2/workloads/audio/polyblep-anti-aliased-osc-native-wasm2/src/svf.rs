use core::f32::consts::PI;

/// Trapezoidal Cytomic State-Variable Filter (2-pole LP/BP/HP)
pub struct CytomicSvf {
    ic1eq: f32,
    ic2eq: f32,
    a1: f32,
    a2: f32,
    a3: f32,
    sample_rate: f32,
}

impl CytomicSvf {
    pub fn new(sample_rate: f32) -> Self {
        let mut s = Self {
            ic1eq: 0.0,
            ic2eq: 0.0,
            a1: 0.0,
            a2: 0.0,
            a3: 0.0,
            sample_rate,
        };
        s.set_params(6000.0, 0.707);
        s
    }

    pub fn set_params(&mut self, cutoff_hz: f32, q: f32) {
        let fc = if cutoff_hz < 20.0 {
            20.0
        } else if cutoff_hz > self.sample_rate * 0.45 {
            self.sample_rate * 0.45
        } else {
            cutoff_hz
        };
        let g = libm::tanf(PI * fc / self.sample_rate);
        let k = 1.0 / if q < 0.5 { 0.5 } else { q };
        self.a1 = 1.0 / (1.0 + g * (g + k));
        self.a2 = g * self.a1;
        self.a3 = g * self.a2;
    }

    #[inline]
    pub fn process_lp(&mut self, v0: f32) -> f32 {
        let v3 = v0 - self.ic2eq;
        let v1 = self.a1 * self.ic1eq + self.a2 * v3;
        let v2 = self.ic2eq + self.a2 * self.ic1eq + self.a3 * v3;
        self.ic1eq = 2.0 * v1 - self.ic1eq;
        self.ic2eq = 2.0 * v2 - self.ic2eq;
        v2
    }
}

/// Computes single-frequency DFT magnitude squared via Goertzel algorithm.
pub fn goertzel_power(samples: &[f32], target_hz: f32, sample_rate: f32) -> f32 {
    let w = 2.0 * PI * target_hz / sample_rate;
    let coeff = 2.0 * libm::cosf(w);
    let mut s1 = 0.0f32;
    let mut s2 = 0.0f32;
    for &x in samples {
        let s0 = x + coeff * s1 - s2;
        s2 = s1;
        s1 = s0;
    }
    let power = s1 * s1 + s2 * s2 - coeff * s1 * s2;
    if power < 0.0 { 0.0 } else { power }
}
