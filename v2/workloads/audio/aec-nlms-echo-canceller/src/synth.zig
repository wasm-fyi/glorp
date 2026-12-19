const std = @import("std");

pub const Vec4 = @Vector(4, f32);

/// Deterministic 16 kHz wideband speech-like far-end and near-end signal generator.
pub const SpeechSynthesizer = struct {
    phase_f0: f32,
    phase_f1: f32,
    phase_f2: f32,
    rng_state: u64,
    env_lp: f32,

    pub fn init(seed: u64) SpeechSynthesizer {
        return .{
            .phase_f0 = 0.0,
            .phase_f1 = 0.0,
            .phase_f2 = 0.0,
            .rng_state = seed,
            .env_lp = 0.0,
        };
    }

    inline fn nextUniform(self: *SpeechSynthesizer) f32 {
        self.rng_state +%= 0x9e3779b97f4a7c15;
        var z = self.rng_state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        z = z ^ (z >> 31);
        const bits: i32 = @bitCast(@as(u32, @truncate(z >> 40)) | 0x3f800000);
        _ = bits;
        const u: f32 = @floatFromInt(@as(u32, @truncate(z >> 40)));
        return (u / 16777216.0) * 2.0 - 1.0;
    }

    /// Generates `out.len` samples at 16 kHz with voiced formants and unvoiced fricatives.
    pub fn generateFarEnd(self: *SpeechSynthesizer, out: []f32) void {
        const fs: f32 = 16000.0;
        for (out, 0..) |*dst, idx| {
            const frame = idx >> 7;
            // Syllable envelope modulation
            const syll_phase = @as(f32, @floatFromInt(idx & 1023)) / 1024.0;
            const target_env: f32 = if ((frame & 7) < 6)
                0.55 + 0.45 * std.math.sin(syll_phase * std.math.pi)
            else
                0.08;
            self.env_lp = 0.992 * self.env_lp + 0.008 * target_env;

            // Pitch contour between 115 Hz and 165 Hz
            const f0 = 135.0 + 25.0 * std.math.sin(@as(f32, @floatFromInt(idx)) * 0.0018);
            const f1 = 520.0 + 180.0 * std.math.cos(@as(f32, @floatFromInt(idx)) * 0.0031);
            const f2 = 1680.0 + 340.0 * std.math.sin(@as(f32, @floatFromInt(idx)) * 0.0047);

            self.phase_f0 += f0 / fs;
            if (self.phase_f0 >= 1.0) self.phase_f0 -= 1.0;
            self.phase_f1 += f1 / fs;
            if (self.phase_f1 >= 1.0) self.phase_f1 -= 1.0;
            self.phase_f2 += f2 / fs;
            if (self.phase_f2 >= 1.0) self.phase_f2 -= 1.0;

            // Soft-clipped glottal pulse + formant harmonics + aspirated noise
            const glottal = 2.0 * self.phase_f0 - 1.0;
            const harm1 = std.math.sin(self.phase_f1 * 2.0 * std.math.pi);
            const harm2 = std.math.sin(self.phase_f2 * 2.0 * std.math.pi);
            const noise = self.nextUniform();

            const voiced = 0.42 * glottal + 0.34 * harm1 + 0.16 * harm2;
            const fricative = if ((frame & 7) == 5) 0.25 * noise else 0.03 * noise;
            dst.* = self.env_lp * (voiced + fricative) * 0.65;
        }
    }

    /// Generates intermittent near-end double-talk speech + low-level mic noise.
    pub fn generateNearEnd(self: *SpeechSynthesizer, out: []f32) void {
        const fs: f32 = 16000.0;
        for (out, 0..) |*dst, idx| {
            const noise = 0.003 * self.nextUniform();
            // Double-talk burst only during middle region [1792..2560)
            if (idx >= 1792 and idx < 2560) {
                const local = @as(f32, @floatFromInt(idx - 1792)) / 768.0;
                const win = std.math.sin(local * std.math.pi);
                self.phase_f0 += 192.0 / fs;
                if (self.phase_f0 >= 1.0) self.phase_f0 -= 1.0;
                self.phase_f1 += 740.0 / fs;
                if (self.phase_f1 >= 1.0) self.phase_f1 -= 1.0;
                const v = std.math.sin(self.phase_f0 * 2.0 * std.math.pi) * 0.5 +
                    std.math.sin(self.phase_f1 * 2.0 * std.math.pi) * 0.3;
                dst.* = win * v * 0.55 + noise;
            } else {
                dst.* = noise;
            }
        }
    }
};
