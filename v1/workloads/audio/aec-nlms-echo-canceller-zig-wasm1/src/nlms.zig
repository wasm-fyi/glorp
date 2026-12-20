const std = @import("std");

pub const Vec4 = @Vector(4, f32);
pub const N_TAPS: usize = 2048;

/// 2048-tap Normalized Least Mean Squares (NLMS) Acoustic Echo Canceller
/// with Geigel double-talk detection, leaky weight regularization, and
/// residual nonlinear echo suppression.
pub const NlmsCanceller = struct {
    weights: [N_TAPS]f32 align(16),
    /// Doubled ring buffer so `x_buf[head .. head + N_TAPS]` is always contiguous.
    x_buf: [N_TAPS * 2]f32 align(16),
    head: usize,
    energy_norm: f32,
    far_peak: f32,
    dtd_hold: u32,
    echo_power_ema: f32,
    err_power_ema: f32,
    sample_count: u32,

    pub fn init() NlmsCanceller {
        var self: NlmsCanceller = undefined;
        @memset(&self.weights, 0.0);
        @memset(&self.x_buf, 0.0);
        self.head = 0;
        self.energy_norm = 1e-6;
        self.far_peak = 0.0;
        self.dtd_hold = 0;
        self.echo_power_ema = 1e-8;
        self.err_power_ema = 1e-8;
        self.sample_count = 0;
        return self;
    }

    fn recomputeEnergyNorm(self: *const NlmsCanceller) f32 {
        const xp: [*]const f32 = @ptrCast(&self.x_buf[self.head]);
        var acc0: Vec4 = @splat(0.0);
        var acc1: Vec4 = @splat(0.0);
        var k: usize = 0;
        while (k < N_TAPS) : (k += 8) {
            const v0: Vec4 = xp[k..][0..4].*;
            const v1: Vec4 = xp[k + 4 ..][0..4].*;
            acc0 += v0 * v0;
            acc1 += v1 * v1;
        }
        return @reduce(.Add, acc0 + acc1);
    }

    pub const StepResult = struct {
        cleaned: f32,
        echo_est: f32,
        raw_err: f32,
        erle_db: f32,
    };

    pub fn processSample(self: *NlmsCanceller, far_x: f32, mic_d: f32) StepResult {
        const oldest = self.x_buf[self.head + N_TAPS - 1];
        self.head = (self.head + N_TAPS - 1) & (N_TAPS - 1);
        self.x_buf[self.head] = far_x;
        self.x_buf[self.head + N_TAPS] = far_x;

        self.energy_norm += far_x * far_x - oldest * oldest;
        if (self.energy_norm < 0.0 or (self.sample_count & 255) == 0) {
            self.energy_norm = self.recomputeEnergyNorm();
        }
        self.sample_count +%= 1;

        const xp: [*]const f32 = @ptrCast(&self.x_buf[self.head]);
        const wp: [*]f32 = @ptrCast(&self.weights[0]);

        // 1. Adaptive FIR prediction y(n) = sum_k w[k] * x[n - k] (16-way unrolled SIMD128)
        var acc0: Vec4 = @splat(0.0);
        var acc1: Vec4 = @splat(0.0);
        var acc2: Vec4 = @splat(0.0);
        var acc3: Vec4 = @splat(0.0);

        var k: usize = 0;
        while (k < N_TAPS) : (k += 16) {
            const x0: Vec4 = xp[k..][0..4].*;
            const w0: Vec4 = wp[k..][0..4].*;
            acc0 += x0 * w0;

            const x1: Vec4 = xp[k + 4 ..][0..4].*;
            const w1: Vec4 = wp[k + 4 ..][0..4].*;
            acc1 += x1 * w1;

            const x2: Vec4 = xp[k + 8 ..][0..4].*;
            const w2: Vec4 = wp[k + 8 ..][0..4].*;
            acc2 += x2 * w2;

            const x3: Vec4 = xp[k + 12 ..][0..4].*;
            const w3: Vec4 = wp[k + 12 ..][0..4].*;
            acc3 += x3 * w3;
        }
        const y_hat = @reduce(.Add, (acc0 + acc1) + (acc2 + acc3));
        const err = mic_d - y_hat;

        // 2. Geigel Double-Talk Detector (DTD)
        const abs_far = @abs(far_x);
        self.far_peak = @max(abs_far, self.far_peak * 0.996);
        const abs_mic = @abs(mic_d);
        if (abs_mic > 0.72 * self.far_peak and abs_mic > 0.04) {
            self.dtd_hold = 240;
        } else if (self.dtd_hold > 0) {
            self.dtd_hold -= 1;
        }

        // 3. Normalized stochastic gradient weight update
        const mu: f32 = if (self.dtd_hold > 0) 0.02 else 0.55;
        const reg: f32 = 1e-4;
        const step_gain = (mu * err) / (self.energy_norm + reg);
        const v_step: Vec4 = @splat(step_gain);
        const v_leak: Vec4 = @splat(0.99998);

        k = 0;
        while (k < N_TAPS) : (k += 16) {
            const x0: Vec4 = xp[k..][0..4].*;
            const w0: Vec4 = wp[k..][0..4].*;
            wp[k..][0..4].* = w0 * v_leak + v_step * x0;

            const x1: Vec4 = xp[k + 4 ..][0..4].*;
            const w1: Vec4 = wp[k + 4 ..][0..4].*;
            wp[k + 4 ..][0..4].* = w1 * v_leak + v_step * x1;

            const x2: Vec4 = xp[k + 8 ..][0..4].*;
            const w2: Vec4 = wp[k + 8 ..][0..4].*;
            wp[k + 8 ..][0..4].* = w2 * v_leak + v_step * x2;

            const x3: Vec4 = xp[k + 12 ..][0..4].*;
            const w3: Vec4 = wp[k + 12 ..][0..4].*;
            wp[k + 12 ..][0..4].* = w3 * v_leak + v_step * x3;
        }

        // 4. Residual Echo Suppression (RES) and ERLE tracking
        self.echo_power_ema = 0.99 * self.echo_power_ema + 0.01 * (mic_d * mic_d);
        self.err_power_ema = 0.99 * self.err_power_ema + 0.01 * (err * err);
        const erle = 10.0 * std.math.log10((self.echo_power_ema + 1e-9) / (self.err_power_ema + 1e-9));

        const res_gain: f32 = if (self.dtd_hold > 0)
            1.0
        else
            @max(0.15, 1.0 - 0.55 * (@abs(y_hat) / (@abs(err) + @abs(y_hat) + 1e-5)));

        return .{
            .cleaned = err * res_gain,
            .echo_est = y_hat,
            .raw_err = err,
            .erle_db = erle,
        };
    }
};
