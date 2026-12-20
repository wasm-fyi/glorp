const std = @import("std");

pub const NUM_FEATURES: usize = 16;
pub const NUM_CLASSES: usize = 4;
pub const TRAIN_SAMPLES: usize = 256;
pub const TEST_SAMPLES: usize = 128;

pub const Sample = struct {
    features: [NUM_FEATURES]f32 align(16),
    label: u8,
};

/// Generates deterministic 16-feature system telemetry vectors across 4 operational regimes:
///   0: nominal steady-state
///   1: thermal-throttle burst
///   2: network/IO queue saturation
///   3: memory/voltage drift fault
pub fn generateDataset(
    train: *[TRAIN_SAMPLES]Sample,
    test_set: *[TEST_SAMPLES]Sample,
    seed: u64,
) void {
    var prng = std.Random.SplitMix64.init(seed);

    const centroids = [NUM_CLASSES][NUM_FEATURES]f32{
        .{ 0.22, 0.18, 0.35, 0.20, 0.15, 0.25, 0.12, 0.30, 0.10, 0.22, 0.19, 0.28, 0.14, 0.20, 0.16, 0.24 },
        .{ 0.78, 0.85, 0.62, 0.40, 0.30, 0.72, 0.65, 0.25, 0.55, 0.48, 0.70, 0.35, 0.82, 0.60, 0.32, 0.45 },
        .{ 0.45, 0.32, 0.88, 0.91, 0.76, 0.40, 0.28, 0.84, 0.79, 0.33, 0.42, 0.86, 0.38, 0.74, 0.80, 0.36 },
        .{ 0.60, 0.70, 0.42, 0.55, 0.89, 0.83, 0.77, 0.64, 0.41, 0.90, 0.84, 0.58, 0.67, 0.49, 0.72, 0.92 },
    };

    fillSplit(train, &centroids, &prng, 0.19);
    fillSplit(test_set, &centroids, &prng, 0.21);
}

fn fillSplit(
    dst: []Sample,
    centroids: *const [NUM_CLASSES][NUM_FEATURES]f32,
    prng: *std.Random.SplitMix64,
    noise_amp: f32,
) void {
    for (dst, 0..) |*s, idx| {
        const cls: usize = idx % NUM_CLASSES;
        s.label = @intCast(cls);
        const phase: f32 = @as(f32, @floatFromInt(idx)) * 0.17;
        for (0..NUM_FEATURES) |f| {
            const unit_rand = @as(f32, @floatFromInt(prng.next() >> 40)) / 16777216.0;
            const centered = (unit_rand * 2.0 - 1.0) * noise_amp;
            const harmonic = 0.06 * @sin(phase + @as(f32, @floatFromInt(f)) * 0.53);
            s.features[f] = std.math.clamp(centroids[cls][f] + centered + harmonic, 0.0, 1.25);
        }
    }
}
