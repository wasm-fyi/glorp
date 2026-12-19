const std = @import("std");
const fft = @import("fft400.zig");

pub const SAMPLE_RATE: f64 = 16000.0;
pub const N_FFT: usize = fft.N_FFT; // 400
pub const HOP_LENGTH: usize = 160;
pub const N_MELS: usize = 80;
pub const N_FREQ: usize = fft.N_FREQ; // 201
pub const N_FREQ_PAD: usize = 204; // padded to multiple of 4 for clean Vec4f SIMD

pub const Vec4f = @Vector(4, f32);

/// Whisper Slaney Mel scale conversion (linear below 1000 Hz, log above 1000 Hz)
fn hzToMelSlaney(f: f64) f64 {
    const f_min = 0.0;
    const f_sp = 200.0 / 3.0;
    var mel = (f - f_min) / f_sp;
    const min_log_hz = 1000.0;
    const min_log_mel = (min_log_hz - f_min) / f_sp; // 15.0
    const logstep = @log(6.4) / 27.0;
    if (f >= min_log_hz) {
        mel = min_log_mel + @log(f / min_log_hz) / logstep;
    }
    return mel;
}

fn melToHzSlaney(mel: f64) f64 {
    const f_min = 0.0;
    const f_sp = 200.0 / 3.0;
    var freq = f_min + f_sp * mel;
    const min_log_hz = 1000.0;
    const min_log_mel = (min_log_hz - f_min) / f_sp;
    const logstep = @log(6.4) / 27.0;
    if (mel >= min_log_mel) {
        freq = min_log_hz * @exp(logstep * (mel - min_log_mel));
    }
    return freq;
}

pub const WhisperFrontend = struct {
    hann: [N_FFT]f32,
    // Mel filterbank padded to 204 floats per Mel channel for SIMD alignment
    filterbank: [N_MELS][N_FREQ_PAD]f32,
    fft_plan: fft.Fft400Plan,

    pub fn init(self: *WhisperFrontend) void {
        self.fft_plan = fft.Fft400Plan.init();

        // Periodic Hann window: 0.5 * (1 - cos(2*pi*n / N_FFT))
        const two_pi: f64 = 2.0 * std.math.pi;
        for (0..N_FFT) |n| {
            const w = 0.5 * (1.0 - @cos(two_pi * @as(f64, @floatFromInt(n)) / @as(f64, @floatFromInt(N_FFT))));
            self.hann[n] = @floatCast(w);
        }

        // Zero filterbank
        for (0..N_MELS) |m| {
            @memset(&self.filterbank[m], 0.0);
        }

        // Slaney-normalized triangular Mel filterbank (0..8000 Hz, 80 bins)
        const min_mel = hzToMelSlaney(0.0);
        const max_mel = hzToMelSlaney(SAMPLE_RATE * 0.5);
        var mel_pts: [N_MELS + 2]f64 = undefined;
        for (0..N_MELS + 2) |i| {
            const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(N_MELS + 1));
            mel_pts[i] = melToHzSlaney(min_mel + t * (max_mel - min_mel));
        }

        var fft_freqs: [N_FREQ]f64 = undefined;
        for (0..N_FREQ) |k| {
            fft_freqs[k] = @as(f64, @floatFromInt(k)) * (SAMPLE_RATE / @as(f64, @floatFromInt(N_FFT)));
        }

        for (0..N_MELS) |m| {
            const f_left = mel_pts[m];
            const f_center = mel_pts[m + 1];
            const f_right = mel_pts[m + 2];
            const enorm = 2.0 / (f_right - f_left);
            const fdiff_lo = f_center - f_left;
            const fdiff_hi = f_right - f_center;

            for (0..N_FREQ) |k| {
                const fk = fft_freqs[k];
                const lower = (fk - f_left) / fdiff_lo;
                const upper = (f_right - fk) / fdiff_hi;
                const weight = @max(0.0, @min(lower, upper)) * enorm;
                self.filterbank[m][k] = @floatCast(weight);
            }
        }
    }

    /// Tail-recursive STFT frame processor using Wasm 3.0 tail-call (`return_call`)
    /// and `@mulAdd` (`f32x4.relaxed_madd`) for Hann windowing and Mel filterbank GEMV.
    fn processFrameTail(
        self: *const WhisperFrontend,
        pcm: []const f32,
        n_frames: usize,
        frame_idx: usize,
        log_mel_out: []f32,
        max_log_so_far: f32,
    ) f32 {
        if (frame_idx >= n_frames) {
            return max_log_so_far;
        }

        const start = frame_idx * HOP_LENGTH;
        var windowed: [N_FFT]f32 = undefined;
        var i: usize = 0;
        while (i < N_FFT) : (i += 4) {
            const vp: Vec4f = pcm[start + i ..][0..4].*;
            const vw: Vec4f = self.hann[i..][0..4].*;
            windowed[i..][0..4].* = vp * vw;
        }

        var power: [N_FREQ_PAD]f32 = @splat(0.0);
        self.fft_plan.forwardPowerSpectrum(&windowed, power[0..N_FREQ]);

        var frame_max: f32 = max_log_so_far;
        const log10_floor: f32 = 1.0e-10;
        const inv_ln10: f32 = @floatCast(1.0 / @log(10.0));

        for (0..N_MELS) |m| {
            var acc: Vec4f = @splat(0.0);
            var k: usize = 0;
            while (k < N_FREQ_PAD) : (k += 4) {
                const vp: Vec4f = power[k..][0..4].*;
                const vf: Vec4f = self.filterbank[m][k..][0..4].*;
                acc = @mulAdd(Vec4f, vp, vf, acc);
            }
            const mel_energy = @max(@reduce(.Add, acc), log10_floor);
            const log_val = @log(mel_energy) * inv_ln10;
            log_mel_out[frame_idx * N_MELS + m] = log_val;
            if (log_val > frame_max) {
                frame_max = log_val;
            }
        }

        return @call(.always_tail, processFrameTail, .{
            self,
            pcm,
            n_frames,
            frame_idx + 1,
            log_mel_out,
            frame_max,
        });
    }

    pub fn computeLogMelSpectrogram(
        self: *const WhisperFrontend,
        pcm: []const f32,
        n_frames: usize,
        log_mel_out: []f32,
    ) f32 {
        const global_max = self.processFrameTail(pcm, n_frames, 0, log_mel_out, -1.0e30);
        const clamp_min = global_max - 8.0;

        // Dynamic-range clamping & Whisper normalization: (clamp(x, max - 8.0) + 4.0) / 4.0
        const total = n_frames * N_MELS;
        const v_min: Vec4f = @splat(clamp_min);
        const v_bias: Vec4f = @splat(1.0);
        const v_scale: Vec4f = @splat(0.25);

        var idx: usize = 0;
        while (idx + 4 <= total) : (idx += 4) {
            const vx: Vec4f = log_mel_out[idx..][0..4].*;
            const vc = @max(vx, v_min);
            log_mel_out[idx..][0..4].* = @mulAdd(Vec4f, vc, v_scale, v_bias);
        }
        while (idx < total) : (idx += 1) {
            const clamped = @max(log_mel_out[idx], clamp_min);
            log_mel_out[idx] = (clamped + 4.0) * 0.25;
        }
        return global_max;
    }
};
