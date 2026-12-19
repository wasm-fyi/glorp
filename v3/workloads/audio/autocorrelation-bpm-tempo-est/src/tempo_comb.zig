const std = @import("std");
const fft_odf = @import("fft_odf.zig");

pub const MIN_LAG: usize = 20; // 80 Hz / 20 = 4.0 Hz = 240 BPM
pub const MAX_LAG: usize = 128; // 80 Hz / 128 = 0.625 Hz = 37.5 BPM
pub const N_LAGS: usize = MAX_LAG - MIN_LAG + 1; // 109 lags
pub const WIN_LEN: usize = 512;
pub const WIN_HOP: usize = 64;
pub const N_WINDOWS: usize = (fft_odf.N_FRAMES - WIN_LEN) / WIN_HOP + 1;

extern "env" fn trellis_comb_acf_4x(odf_ptr: u64, win_start: u32, win_len: u32, lag: u32) f32;

pub const TempoResult = struct {
    global_bpm: f32,
    local_lag: []f32,
    tempogram_energy: f64,
};

pub fn estimateTempogram(allocator: std.mem.Allocator, odf: []const f32) !TempoResult {
    var local_lag = try allocator.alloc(f32, fft_odf.N_FRAMES);
    var global_hist = try allocator.alloc(f64, N_LAGS);
    defer allocator.free(global_hist);
    @memset(global_hist, 0.0);

    var win_best_lags = try allocator.alloc(f32, N_WINDOWS);
    defer allocator.free(win_best_lags);

    var tempogram_energy: f64 = 0.0;
    const odf_addr: u64 = @intFromPtr(odf.ptr);

    var acf_raw: [N_LAGS]f32 = undefined;

    for (0..N_WINDOWS) |w| {
        const start = w * WIN_HOP;

        // Compute unbiased autocorrelation across [MIN_LAG .. MAX_LAG] using Wasm 3.0 relaxed-simd FMA kernel
        for (0..N_LAGS) |li| {
            const lag = MIN_LAG + li;
            const raw = trellis_comb_acf_4x(odf_addr, @intCast(start), @intCast(WIN_LEN - lag), @intCast(lag));
            const denom = @as(f32, @floatFromInt(WIN_LEN - lag));
            acf_raw[li] = raw / denom;
        }

        // Apply comb-filter harmonic sum (tau, 2*tau, 3*tau) + Rayleigh perceptual tempo prior (centered at 120 BPM = lag 40)
        var best_score: f32 = -1.0;
        var best_lag: f32 = 40.0;
        for (0..N_LAGS) |li| {
            const lag = MIN_LAG + li;
            var comb = acf_raw[li];
            if (lag * 2 <= MAX_LAG) {
                comb += 0.5 * acf_raw[lag * 2 - MIN_LAG];
            }
            if (lag * 3 <= MAX_LAG) {
                comb += 0.25 * acf_raw[lag * 3 - MIN_LAG];
            }
            const bpm = (60.0 * fft_odf.ODF_RATE_HZ) / @as(f32, @floatFromInt(lag));
            const log_ratio = @log(bpm / 120.0) / 1.4;
            const prior = @exp(-0.5 * log_ratio * log_ratio);
            const score = comb * prior;

            global_hist[li] += @as(f64, score);
            tempogram_energy += @as(f64, score);
            if (score > best_score) {
                best_score = score;
                best_lag = @floatFromInt(lag);
            }
        }
        win_best_lags[w] = best_lag;
    }

    // Interpolate smooth local tempo lag per ODF frame
    for (0..fft_odf.N_FRAMES) |t| {
        const w_pos = @as(f32, @floatFromInt(t)) / @as(f32, @floatFromInt(WIN_HOP));
        const wi = @min(N_WINDOWS - 1, @as(usize, @intFromFloat(w_pos)));
        const wi_next = @min(N_WINDOWS - 1, wi + 1);
        const frac = w_pos - @floor(w_pos);
        local_lag[t] = win_best_lags[wi] * (1.0 - frac) + win_best_lags[wi_next] * frac;
    }

    var best_global_idx: usize = 0;
    for (1..N_LAGS) |li| {
        if (global_hist[li] > global_hist[best_global_idx]) {
            best_global_idx = li;
        }
    }
    const global_lag = @as(f32, @floatFromInt(MIN_LAG + best_global_idx));
    const global_bpm = (60.0 * fft_odf.ODF_RATE_HZ) / global_lag;

    return .{
        .global_bpm = global_bpm,
        .local_lag = local_lag,
        .tempogram_energy = tempogram_energy,
    };
}
