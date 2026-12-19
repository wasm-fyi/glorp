const std = @import("std");
const dattorro = @import("dattorro.zig");

pub fn synthExcitation(in_l: []f32, in_r: []f32, seed: u32, fs: f32) void {
    const n = in_l.len;
    const base_hz: f32 = 196.0 * (1.0 + 0.12 * @as(f32, @floatFromInt(seed)));
    for (0..n) |i| {
        const t: f64 = @as(f64, @floatFromInt(i)) / @as(f64, fs);
        // Short percussive impulse + melodic pluck burst in first 25% of buffer,
        // leaving 75% silence so the reverberant plate tail blooms and decays cleanly.
        if (i < n / 4) {
            const env: f32 = @floatCast(@exp(-18.0 * t));
            var sig: f32 = 0.0;
            for (1..6) |h| {
                const hf = @as(f64, base_hz) * @as(f64, @floatFromInt(h));
                sig += @as(f32, @floatCast(@sin(2.0 * std.math.pi * hf * t))) / @as(f32, @floatFromInt(h));
            }
            if (i == 4) sig += 0.85; // crisp impulse transient
            in_l[i] = 0.45 * sig * env;
            in_r[i] = 0.40 * sig * env * (if ((seed & 1) == 0) @as(f32, 0.9) else @as(f32, -0.9));
        } else {
            in_l[i] = 0.0;
            in_r[i] = 0.0;
        }
    }
}

pub fn verifyPlateImpulseDecay(alloc: std.mem.Allocator) !bool {
    const cfg = dattorro.DattorroConfig{
        .sample_rate = 29761.0,
        .pre_delay_ms = 2.0,
        .bandwidth = 0.85,
        .input_diff1 = 0.75,
        .input_diff2 = 0.625,
        .decay = 0.65,
        .decay_diff1 = 0.70,
        .decay_diff2 = 0.50,
        .damping = 0.25,
        .mod_rate_hz = 1.0,
        .mod_excursion_ms = 0.4,
        .wet_mix = 1.0,
    };
    var plate = try dattorro.DattorroPlate.init(alloc, cfg);

    var early_e: f64 = 0.0;
    var late_e: f64 = 0.0;
    for (0..8192) |i| {
        const x: f32 = if (i == 0) 1.0 else 0.0;
        const y = plate.processSample(x, x);
        if (@abs(y.l) > 2.0 or @abs(y.r) > 2.0) return false;
        const e = @as(f64, y.l) * @as(f64, y.l) + @as(f64, y.r) * @as(f64, y.r);
        if (i >= 512 and i < 2048) early_e += e;
        if (i >= 6144 and i < 8192) late_e += e;
    }

    // Must produce substantial diffuse tail and strictly decay over time
    if (early_e < 0.05) return false;
    if (late_e >= early_e) return false;
    return true;
}
