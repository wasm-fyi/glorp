const std = @import("std");
const mel = @import("mel.zig");
const fft = @import("fft400.zig");

const CLIP_SAMPLES: usize = 16000 + mel.N_FFT; // 1.0s + 1 frame lookahead -> 101 frames
const N_FRAMES: usize = (CLIP_SAMPLES - mel.N_FFT) / mel.HOP_LENGTH + 1;
const NUM_CLIPS: usize = 3;

var g_frontend: mel.WhisperFrontend = undefined;
var g_pcm_buf: [CLIP_SAMPLES]f32 = undefined;
var g_mel_out: [N_FRAMES * mel.N_MELS]f32 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

/// Synthesizes deterministic 16kHz speech-like formant + pitch-glide + fricative PCM
fn synthesizeClip(clip_idx: usize, pcm: []f32) void {
    var rng: u64 = 0x5748_4953_5045_5200 +% @as(u64, clip_idx) *% 0x9e3779b97f4a7c15;
    const f0_base: f64 = switch (clip_idx) {
        0 => 125.0,
        1 => 210.0,
        else => 165.0,
    };
    const f1_base: f64 = 520.0 + @as(f64, @floatFromInt(clip_idx)) * 110.0;
    const f2_base: f64 = 1650.0 - @as(f64, @floatFromInt(clip_idx)) * 180.0;
    const sr: f64 = 16000.0;
    const two_pi: f64 = 2.0 * std.math.pi;

    var phase0: f64 = 0.0;
    var phase1: f64 = 0.0;
    var phase2: f64 = 0.0;
    var phase3: f64 = 0.0;

    for (0..pcm.len) |n| {
        const t = @as(f64, @floatFromInt(n)) / sr;
        const env = 0.55 + 0.45 * @sin(two_pi * (2.5 + 0.7 * @as(f64, @floatFromInt(clip_idx))) * t);
        const f0 = f0_base * (1.0 + 0.12 * @sin(two_pi * 1.5 * t));
        const f1 = f1_base + 140.0 * @sin(two_pi * 3.1 * t);
        const f2 = f2_base + 320.0 * @cos(two_pi * 2.3 * t);

        phase0 += two_pi * f0 / sr;
        phase1 += two_pi * f1 / sr;
        phase2 += two_pi * f2 / sr;
        phase3 += two_pi * (f2 * 1.75) / sr;

        // Pseudo-random unvoiced aspiration bursts
        const u_raw = @as(i64, @bitCast(splitmix64(&rng) >> 11));
        const noise = (@as(f64, @floatFromInt(u_raw & 0xffff)) / 32768.0 - 1.0) * 0.04;

        const voiced = 0.45 * @sin(phase0) + 0.30 * @sin(phase1) + 0.18 * @sin(phase2) + 0.09 * @sin(phase3);
        pcm[n] = @floatCast(env * voiced + noise);
    }
}

/// Verify Parseval's energy conservation theorem on frame 0:
/// sum_{n=0}^{N-1} x[n]^2 == (1/N) * (|X[0]|^2 + |X[N/2]|^2 + 2 * sum_{k=1}^{N/2-1} |X[k]|^2)
fn verifyParseval(frontend: *const mel.WhisperFrontend, pcm: []const f32) bool {
    var windowed: [fft.N_FFT]f32 = undefined;
    var time_energy: f64 = 0.0;
    for (0..fft.N_FFT) |i| {
        const w = pcm[i] * frontend.hann[i];
        windowed[i] = w;
        time_energy += @as(f64, w) * @as(f64, w);
    }
    var pwr: [fft.N_FREQ]f32 = undefined;
    frontend.fft_plan.forwardPowerSpectrum(&windowed, &pwr);

    var freq_energy: f64 = @as(f64, pwr[0]) + @as(f64, pwr[fft.N_FREQ - 1]);
    for (1..fft.N_FREQ - 1) |k| {
        freq_energy += 2.0 * @as(f64, pwr[k]);
    }
    freq_energy /= @as(f64, @floatFromInt(fft.N_FFT));
    const rel_err = @abs(time_energy - freq_energy) / @max(time_energy, 1.0e-6);
    return rel_err < 1.0e-4;
}

export fn benchmark() u64 {
    g_frontend.init();

    var hash: u64 = 14695981039346656037;
    hash = fnvMix(hash, @as(u64, N_FRAMES));
    hash = fnvMix(hash, @as(u64, mel.N_MELS));

    for (0..NUM_CLIPS) |clip_idx| {
        synthesizeClip(clip_idx, &g_pcm_buf);
        if (clip_idx == 0 and !verifyParseval(&g_frontend, &g_pcm_buf)) {
            return 0xDEAD_BEEF_0001;
        }

        const gmax = g_frontend.computeLogMelSpectrogram(&g_pcm_buf, N_FRAMES, &g_mel_out);
        const q_max: i64 = @intFromFloat(@round(@as(f64, gmax) * 10000.0));
        hash = fnvMix(hash, @bitCast(q_max));

        // Quantize spectrogram bins to 1e-4 precision and accumulate summary energy
        var band_energy: [4]f64 = .{ 0.0, 0.0, 0.0, 0.0 };
        for (0..N_FRAMES) |t| {
            for (0..mel.N_MELS) |m| {
                const v = g_mel_out[t * mel.N_MELS + m];
                band_energy[m / 20] += @as(f64, v);
                const q: i32 = @intFromFloat(@round(@as(f64, v) * 10000.0));
                hash = fnvMix(hash, @bitCast(@as(i64, q)));
            }
        }
        for (band_energy) |be| {
            const qb: i64 = @intFromFloat(@round(be * 100.0));
            hash = fnvMix(hash, @bitCast(qb));
        }
    }

    return hash;
}
