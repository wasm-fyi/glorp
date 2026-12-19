const std = @import("std");

pub const FFT_SIZE: usize = 256;
pub const HALF_FFT: usize = FFT_SIZE / 2;
pub const ODF_RATE_HZ: f32 = 80.0; // 12.5 ms ODF hop -> 6400 frames = 80 seconds
pub const N_FRAMES: usize = 6400;
pub const N_BANDS: usize = 24;

pub const StftState = struct {
    hann: [FFT_SIZE]f32,
    tw_cos: [HALF_FFT]f32,
    tw_sin: [HALF_FFT]f32,
    bitrev: [FFT_SIZE]u16,
    prev_mag: [N_BANDS]f32,

    pub fn init() StftState {
        var s: StftState = undefined;
        for (0..FFT_SIZE) |i| {
            const angle = (2.0 * std.math.pi * @as(f32, @floatFromInt(i))) / @as(f32, @floatFromInt(FFT_SIZE - 1));
            s.hann[i] = 0.5 * (1.0 - @cos(angle));

            var x = i;
            var r: usize = 0;
            for (0..8) |_| {
                r = (r << 1) | (x & 1);
                x >>= 1;
            }
            s.bitrev[i] = @intCast(r);
        }
        for (0..HALF_FFT) |k| {
            const angle = -(2.0 * std.math.pi * @as(f32, @floatFromInt(k))) / @as(f32, @floatFromInt(FFT_SIZE));
            s.tw_cos[k] = @cos(angle);
            s.tw_sin[k] = @sin(angle);
        }
        @memset(&s.prev_mag, 0.0);
        return s;
    }

    fn fftInPlace(self: *const StftState, re: *[FFT_SIZE]f32, im: *[FFT_SIZE]f32) void {
        for (0..FFT_SIZE) |i| {
            const j = self.bitrev[i];
            if (i < j) {
                std.mem.swap(f32, &re[i], &re[j]);
                std.mem.swap(f32, &im[i], &im[j]);
            }
        }
        var half_step: usize = 1;
        var tw_stride: usize = HALF_FFT;
        while (half_step < FFT_SIZE) {
            const step = half_step << 1;
            var group: usize = 0;
            while (group < FFT_SIZE) : (group += step) {
                var tw_idx: usize = 0;
                for (0..half_step) |k| {
                    const idx0 = group + k;
                    const idx1 = idx0 + half_step;
                    const wr = self.tw_cos[tw_idx];
                    const wi = self.tw_sin[tw_idx];
                    const xr = re[idx1];
                    const xi = im[idx1];
                    const tr = xr * wr - xi * wi;
                    const ti = xr * wi + xi * wr;
                    re[idx1] = re[idx0] - tr;
                    im[idx1] = im[idx0] - ti;
                    re[idx0] += tr;
                    im[idx0] += ti;
                    tw_idx += tw_stride;
                }
            }
            half_step = step;
            tw_stride >>= 1;
        }
    }

    /// Synthesize expressive multi-tempo audio frame & compute log-compressed spectral flux ODF.
    pub fn computeTrackODF(self: *StftState, allocator: std.mem.Allocator) ![]f32 {
        var odf = try allocator.alloc(f32, N_FRAMES);
        var re: [FFT_SIZE]f32 = undefined;
        var im: [FFT_SIZE]f32 = undefined;

        var phase_beat: f32 = 0.0;
        var rng: u64 = 0xB9A77EA720260001;

        for (0..N_FRAMES) |t| {
            // Expressive rubato tempo profile: 98 BPM -> 124 BPM -> rubato wave -> 112 BPM
            const t_sec = @as(f32, @floatFromInt(t)) / ODF_RATE_HZ;
            const bpm_base: f32 = if (t < 1600)
                98.0
            else if (t < 3600)
                124.0 + 4.5 * @sin(2.0 * std.math.pi * 0.08 * t_sec)
            else if (t < 5000)
                134.0 - 12.0 * (@as(f32, @floatFromInt(t - 3600)) / 1400.0)
            else
                110.0 + 3.0 * @cos(2.0 * std.math.pi * 0.12 * t_sec);

            const beats_per_frame = (bpm_base / 60.0) / ODF_RATE_HZ;
            const prev_phase = phase_beat;
            phase_beat += beats_per_frame;

            const is_downbeat = (@floor(phase_beat) > @floor(prev_phase));
            const is_halfbeat = (@floor(phase_beat * 2.0) > @floor(prev_phase * 2.0));

            // Frame-level transient + harmonic excitation
            const beat_frac = phase_beat - @floor(phase_beat);
            const kick_env: f32 = @exp(-beat_frac * 9.5);
            const hat_env: f32 = if (is_halfbeat or beat_frac > 0.5) @exp(-@mod(beat_frac, 0.5) * 14.0) else 0.0;

            for (0..FFT_SIZE) |n| {
                const fn_f = @as(f32, @floatFromInt(n)) / 16000.0;
                rng = rng *% 6364136223846793005 +% 1442695040888963407;
                const noise = (@as(f32, @floatFromInt(rng >> 40)) / 16777216.0) - 0.5;
                const kick = kick_env * @sin(2.0 * std.math.pi * (85.0 + 180.0 * @exp(-fn_f * 90.0)) * fn_f);
                const snare = (if (is_downbeat) @as(f32, 0.45) else @as(f32, 0.18)) * hat_env * noise;
                const bass = 0.25 * @sin(2.0 * std.math.pi * 110.0 * (fn_f + t_sec));
                re[n] = (kick + snare + bass) * self.hann[n];
                im[n] = 0.0;
            }

            self.fftInPlace(&re, &im);

            // 24-band log-magnitude spectral flux (half-wave rectified)
            var flux: f32 = 0.0;
            const bins_per_band = HALF_FFT / N_BANDS; // 5 bins
            for (0..N_BANDS) |b| {
                var e: f32 = 0.0;
                const start = b * bins_per_band;
                for (0..bins_per_band) |j| {
                    const idx = start + j;
                    e += re[idx] * re[idx] + im[idx] * im[idx];
                }
                const log_mag = @log(1.0 + 12.0 * @sqrt(e));
                const diff = log_mag - self.prev_mag[b];
                if (diff > 0.0) {
                    const weight: f32 = if (b < 6) 1.35 else 1.0;
                    flux += diff * weight;
                }
                self.prev_mag[b] = log_mag;
            }
            odf[t] = flux;
        }

        // Subtract adaptive local moving mean (15-frame window) & half-wave rectify
        var norm_odf = try allocator.alloc(f32, N_FRAMES);
        for (0..N_FRAMES) |t| {
            const lo = if (t >= 7) t - 7 else 0;
            const hi = @min(N_FRAMES, t + 8);
            var mean: f32 = 0.0;
            for (lo..hi) |k| mean += odf[k];
            mean /= @as(f32, @floatFromInt(hi - lo));
            const v = odf[t] - 0.88 * mean;
            norm_odf[t] = if (v > 0.0) v else 0.0;
        }
        allocator.free(odf);
        return norm_odf;
    }
};
