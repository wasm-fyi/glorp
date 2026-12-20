const std = @import("std");

pub const Vec4 = @Vector(4, f32);
pub const SAMPLE_RATE: f32 = 48000.0;
pub const SPEED_OF_SOUND: f32 = 343.0;

pub const AcousticParams = struct {
    delay_samples: Vec4,
    distance_gain: Vec4,
    air_lp_alpha: Vec4,
    pan_left: Vec4,
    pan_right: Vec4,
};

/// 4 simultaneous moving 3D audio sources around a stationary binaural listener at origin.
pub const SceneTrajectories = struct {
    /// Source positions (x, y, z) in meters for 4 voices (SoA layout for SIMD4)
    x: Vec4,
    y: Vec4,
    z: Vec4,
    /// Oscillator phases for deterministic source audio generation
    phase_a: Vec4,
    phase_b: Vec4,

    pub fn init() SceneTrajectories {
        return .{
            .x = .{ -90.0, 18.0, 45.0, -12.0 },
            .y = .{ 4.5, 0.0, -8.0, 15.0 },
            .z = .{ 2.0, -3.0, 6.0, 1.5 },
            .phase_a = .{ 0.0, 0.17, 0.31, 0.63 },
            .phase_b = .{ 0.05, 0.22, 0.44, 0.79 },
        };
    }

    /// Advances 4 moving 3D sources by one sample (dt = 1 / 48000 s) and computes
    /// propagation delay in samples, inverse-distance spreading, ISO-9613 air damping, and stereo gains.
    pub fn step(self: *SceneTrajectories, sample_idx: usize) AcousticParams {
        const t = @as(f32, @floatFromInt(sample_idx)) / SAMPLE_RATE;

        // Source 0: fast highway flyby along +X at 52 m/s
        const x0 = -90.0 + 52.0 * t * 12.0;
        const y0: f32 = 4.2;
        const z0: f32 = 1.8;

        // Source 1: high-speed circular orbit at radius 16 m, 2.4 rad/s
        const ang1 = t * 2.4 * 8.0;
        const x1 = 16.0 * std.math.cos(ang1);
        const y1 = 16.0 * std.math.sin(ang1);
        const z1 = 2.0 * std.math.sin(ang1 * 0.5);

        // Source 2: swooping figure-8 trajectory
        const ang2 = t * 1.9 * 8.0;
        const x2 = 28.0 * std.math.sin(ang2);
        const y2 = 14.0 * std.math.sin(ang2 * 2.0) + 6.0;
        const z2 = 4.5 * std.math.cos(ang2);

        // Source 3: radial oscillatory approach & retreat
        const x3 = 8.0 + 22.0 * std.math.sin(t * 3.1 * 8.0);
        const y3 = -5.0 + 6.0 * std.math.cos(t * 1.4 * 8.0);
        const z3: f32 = 1.2;

        self.x = .{ x0, x1, x2, x3 };
        self.y = .{ y0, y1, y2, y3 };
        self.z = .{ z0, z1, z2, z3 };

        const dist_sq = self.x * self.x + self.y * self.y + self.z * self.z + @as(Vec4, @splat(1.0));
        const dist = @sqrt(dist_sq);

        // Acoustic propagation delay in samples (clamped to ring capacity [4.0 .. 3900.0])
        const raw_delay = dist * @as(Vec4, @splat(SAMPLE_RATE / SPEED_OF_SOUND));
        const delay_samples = @min(@max(raw_delay, @as(Vec4, @splat(4.0))), @as(Vec4, @splat(3900.0)));

        // Inverse distance attenuation (reference 1.0 m)
        const distance_gain = @as(Vec4, @splat(1.8)) / (dist + @as(Vec4, @splat(0.8)));

        // Distance-dependent 1-pole air-absorption lowpass coefficient (closer = brighter)
        const air_lp_alpha = @min(@max(@as(Vec4, @splat(0.92)) - dist * @as(Vec4, @splat(0.008)), @as(Vec4, @splat(0.18))), @as(Vec4, @splat(0.92)));

        // Constant-power azimuth stereo panning from x / dist
        const azimuth = @min(@max(self.x / dist, @as(Vec4, @splat(-1.0))), @as(Vec4, @splat(1.0)));
        const norm_pan = (azimuth + @as(Vec4, @splat(1.0))) * @as(Vec4, @splat(0.5));
        const pan_left = @sqrt(@as(Vec4, @splat(1.0)) - norm_pan);
        const pan_right = @sqrt(norm_pan);

        return .{
            .delay_samples = delay_samples,
            .distance_gain = distance_gain,
            .air_lp_alpha = air_lp_alpha,
            .pan_left = pan_left,
            .pan_right = pan_right,
        };
    }

    /// Generates rich harmonic + pulse waveforms for the 4 moving sources simultaneously.
    pub fn nextSourceSamples(self: *SceneTrajectories) Vec4 {
        const inc_a: Vec4 = .{ 118.0 / SAMPLE_RATE, 440.0 / SAMPLE_RATE, 261.63 / SAMPLE_RATE, 196.0 / SAMPLE_RATE };
        const inc_b: Vec4 = .{ 236.0 / SAMPLE_RATE, 660.0 / SAMPLE_RATE, 392.45 / SAMPLE_RATE, 588.0 / SAMPLE_RATE };
        const one: Vec4 = @splat(1.0);
        const two: Vec4 = @splat(2.0);

        self.phase_a += inc_a;
        self.phase_a = @select(f32, self.phase_a >= one, self.phase_a - one, self.phase_a);
        self.phase_b += inc_b;
        self.phase_b = @select(f32, self.phase_b >= one, self.phase_b - one, self.phase_b);

        // Sawtooth + triangle harmonic synth
        const saw = self.phase_a * two - one;
        const tri = @abs(self.phase_b * @as(Vec4, @splat(4.0)) - two) - one;
        return saw * @as(Vec4, @splat(0.55)) + tri * @as(Vec4, @splat(0.45));
    }
};
