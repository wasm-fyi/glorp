const std = @import("std");
const fft_odf = @import("fft_odf.zig");

extern "env" fn trellis_store_dp(t: u32, cum_score: f32, backptr: i32) void;
extern "env" fn trellis_load_score(t: u32) f32;
extern "env" fn trellis_load_backptr(t: u32) i32;

pub const BeatTrackResult = struct {
    num_beats: usize,
    mean_ibi_frames: f32,
    rubato_std_frames: f32,
    final_score: f32,
    beat_checksum: u64,
};

/// Ellis (2007) dynamic programming beat tracker over the multi-memory DP trellis.
pub fn trackBeatsDP(odf: []const f32, local_lag: []const f32) BeatTrackResult {
    const tightness: f32 = 42.0;

    for (0..fft_odf.N_FRAMES) |t| {
        const target_t = local_lag[t];
        const min_tau: usize = @max(10, @as(usize, @intFromFloat(@max(10.0, target_t * 0.5))));
        const max_tau: usize = @min(180, @as(usize, @intFromFloat(@min(180.0, target_t * 2.0))));

        var best_prev_score: f32 = 0.0;
        var best_prev_idx: i32 = -1;

        if (t > min_tau) {
            best_prev_score = -1.0e9;
            var tau = min_tau;
            while (tau <= max_tau and tau <= t) : (tau += 1) {
                const prev_t = t - tau;
                const prev_c = trellis_load_score(@intCast(prev_t));
                const log_err = @log(@as(f32, @floatFromInt(tau)) / target_t);
                const cand = prev_c - tightness * log_err * log_err;
                if (cand > best_prev_score) {
                    best_prev_score = cand;
                    best_prev_idx = @intCast(prev_t);
                }
            }
            if (best_prev_score < 0.0) {
                best_prev_score = 0.0;
                best_prev_idx = -1;
            }
        }

        const total = odf[t] + best_prev_score;
        trellis_store_dp(@intCast(t), total, best_prev_idx);
    }

    // Find highest-scoring terminal beat in final 2 seconds
    var end_t: usize = fft_odf.N_FRAMES - 1;
    var best_end_score: f32 = -1.0e9;
    const tail_start = fft_odf.N_FRAMES - 160;
    for (tail_start..fft_odf.N_FRAMES) |t| {
        const s = trellis_load_score(@intCast(t));
        if (s > best_end_score) {
            best_end_score = s;
            end_t = t;
        }
    }

    // Backtrack beat trajectory from DP trellis in Memory 1
    var cur: i32 = @intCast(end_t);
    var num_beats: usize = 0;
    var sum_ibi: f32 = 0.0;
    var sum_ibi2: f32 = 0.0;
    var ibi_count: usize = 0;
    var prev_beat: i32 = -1;
    var h: u64 = 14695981039346656037;

    while (cur >= 0 and num_beats < fft_odf.N_FRAMES) {
        h ^= @as(u64, @intCast(cur));
        h *%= 1099511628211;
        if (prev_beat >= 0) {
            const ibi = @as(f32, @floatFromInt(prev_beat - cur));
            sum_ibi += ibi;
            sum_ibi2 += ibi * ibi;
            ibi_count += 1;
        }
        prev_beat = cur;
        cur = trellis_load_backptr(@intCast(cur));
        num_beats += 1;
    }

    const mean_ibi = if (ibi_count > 0) sum_ibi / @as(f32, @floatFromInt(ibi_count)) else 0.0;
    const var_ibi = if (ibi_count > 0) @max(0.0, (sum_ibi2 / @as(f32, @floatFromInt(ibi_count))) - mean_ibi * mean_ibi) else 0.0;

    return .{
        .num_beats = num_beats,
        .mean_ibi_frames = mean_ibi,
        .rubato_std_frames = @sqrt(var_ibi),
        .final_score = best_end_score,
        .beat_checksum = h,
    };
}
