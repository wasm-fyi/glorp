const std = @import("std");

pub const DIM: usize = 16;
pub const N_TRAIN: usize = 160;
pub const N_TEST: usize = 96;

pub const Vec16 = [DIM]f32;

pub const Dataset = struct {
    x_train: [N_TRAIN]Vec16 align(16),
    y_train: [N_TRAIN]f32,
    x_test: [N_TEST]Vec16 align(16),
    y_test: [N_TEST]f32,
};

/// Generates a non-linearly separable 16D radial-shell + spiral manifold binary dataset
/// with deterministic noise so RBF-kernel SVM achieves high separation accuracy.
pub fn generateManifold(ds: *Dataset, seed: u64) void {
    var prng = std.Random.SplitMix64.init(seed);
    fillSamples(&ds.x_train, &ds.y_train, &prng, 0.14);
    fillSamples(&ds.x_test, &ds.y_test, &prng, 0.16);
}

fn fillSamples(
    xs: []Vec16,
    ys: []f32,
    prng: *std.Random.SplitMix64,
    jitter_amp: f32,
) void {
    for (xs, 0..) |*vec, i| {
        const is_pos = (i & 1) == 0;
        ys[i] = if (is_pos) 1.0 else -1.0;

        // Inner vs outer hyperspherical shell + twisted harmonic coordinates
        const radius: f32 = if (is_pos) 0.42 else 1.05;
        const theta: f32 = @as(f32, @floatFromInt(i)) * 0.237;
        const phi: f32 = @as(f32, @floatFromInt(i / 2)) * 0.413;

        var norm_sq: f32 = 0.0;
        for (0..DIM) |d| {
            const angle = theta * @as(f32, @floatFromInt((d % 5) + 1)) + phi * @as(f32, @floatFromInt((d / 5) + 1));
            const base = if ((d & 1) == 0) @cos(angle) else @sin(angle);
            const rand_u = @as(f32, @floatFromInt(prng.next() >> 40)) / 16777216.0;
            const val = base * radius + (rand_u * 2.0 - 1.0) * jitter_amp;
            vec[d] = val;
            norm_sq += val * val;
        }
        // Mild radial normalization to keep kernel bandwidths well-conditioned
        const scale = radius / (@sqrt(norm_sq) + 1e-6);
        const blend: f32 = 0.55;
        for (0..DIM) |d| {
            vec[d] = vec[d] * (1.0 - blend) + (vec[d] * scale) * blend;
        }
    }
}
