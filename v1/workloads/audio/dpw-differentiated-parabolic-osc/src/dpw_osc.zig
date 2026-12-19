const std = @import("std");

/// Differentiated Parabolic Wave (DPW) anti-aliased oscillator supporting:
/// - Order-2 DPW (parabolic p^2, 1st-order difference)
/// - Order-3 DPW (cubic p^3 - p, 2nd-order difference with 3-sample history)
/// - Band-limited PWM pulse via phase-offset DPW pair subtraction
pub const DpwOsc = struct {
    sample_rate: f64,
    phase: f64, // bipolar [-1.0, 1.0)
    phase_inc: f64, // 2 * f0 / fs
    scale2: f64, // fs / (4 * f0)
    scale3: f64, // fs^2 / (24 * f0^2)
    z2: f64, // previous parabolic sample for DPW2
    hist3: [3]f64, // 3-sample differentiation history for DPW3

    pub fn init(sample_rate: f64, freq_hz: f64, initial_phase: f64) DpwOsc {
        var osc = DpwOsc{
            .sample_rate = sample_rate,
            .phase = initial_phase,
            .phase_inc = 0.0,
            .scale2 = 1.0,
            .scale3 = 1.0,
            .z2 = 0.0,
            .hist3 = .{ 0.0, 0.0, 0.0 },
        };
        osc.setFrequency(freq_hz);
        osc.primeHistory();
        return osc;
    }

    pub fn setFrequency(self: *DpwOsc, freq_hz: f64) void {
        const min_f = 10.0;
        const max_f = self.sample_rate * 0.45;
        const f = std.math.clamp(freq_hz, min_f, max_f);
        const dt = f / self.sample_rate;
        self.phase_inc = 2.0 * dt;
        self.scale2 = 0.25 / dt;
        self.scale3 = 1.0 / (24.0 * dt * dt);
    }

    pub fn primeHistory(self: *DpwOsc) void {
        const p0 = wrapBipolar(self.phase - self.phase_inc);
        const p1 = wrapBipolar(self.phase - 2.0 * self.phase_inc);
        self.z2 = p0 * p0;
        self.hist3[0] = p0 * p0 * p0 - p0;
        self.hist3[1] = p1 * p1 * p1 - p1;
        self.hist3[2] = 0.0;
    }

    inline fn wrapBipolar(p: f64) f64 {
        var v = p;
        while (v >= 1.0) v -= 2.0;
        while (v < -1.0) v += 2.0;
        return v;
    }

    /// Naive (aliased) sawtooth for spectral baseline comparison.
    pub fn nextNaive(self: *DpwOsc) f64 {
        const y = self.phase;
        self.phase = wrapBipolar(self.phase + self.phase_inc);
        return y;
    }

    /// Order-2 DPW sawtooth: differentiates parabolic waveshape y = p^2.
    pub fn nextDpw2(self: *DpwOsc) f64 {
        const p = self.phase;
        const sq = p * p;
        const diff = sq - self.z2;
        self.z2 = sq;
        self.phase = wrapBipolar(p + self.phase_inc);
        return diff * self.scale2;
    }

    /// Order-3 DPW sawtooth: 2nd-order finite difference over 3-sample history of (p^3 - p).
    pub fn nextDpw3(self: *DpwOsc) f64 {
        const p = self.phase;
        const poly = p * p * p - p;
        self.hist3[2] = self.hist3[1];
        self.hist3[1] = self.hist3[0];
        self.hist3[0] = poly;
        const d2 = self.hist3[0] - 2.0 * self.hist3[1] + self.hist3[2];
        self.phase = wrapBipolar(p + self.phase_inc);
        return d2 * self.scale3;
    }
};

pub const DpwPwmOsc = struct {
    saw_a: DpwOsc,
    saw_b: DpwOsc,
    dc_offset: f64,

    pub fn init(sample_rate: f64, freq_hz: f64, duty: f64) DpwPwmOsc {
        const clamped_duty = std.math.clamp(duty, 0.05, 0.95);
        const shift = 2.0 * clamped_duty;
        return .{
            .saw_a = DpwOsc.init(sample_rate, freq_hz, -1.0),
            .saw_b = DpwOsc.init(sample_rate, freq_hz, DpwOsc.wrapBipolar(-1.0 + shift)),
            .dc_offset = 2.0 * clamped_duty - 1.0,
        };
    }

    pub fn nextSample(self: *DpwPwmOsc) f64 {
        return 0.5 * (self.saw_a.nextDpw3() - self.saw_b.nextDpw3()) + self.dc_offset;
    }
};
