const std = @import("std");
const traj = @import("trajectory.zig");
const doppler = @import("doppler.zig");

const TOTAL_SAMPLES: usize = 8192;

var bank: doppler.HermiteDopplerBank = undefined;
var stereo_out: [TOTAL_SAMPLES * 2]f32 align(16) = undefined;
var scratch_copy: [256]f32 align(16) = undefined;

inline fn fnv1a64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 1099511628211;
    return x;
}

export fn benchmark() u64 {
    bank = doppler.HermiteDopplerBank.init();
    @memset(&stereo_out, 0.0);
    bank.prefillHistory(.{ 0.1, -0.1, 0.05, -0.05 });

    var scene = traj.SceneTrajectories.init();
    var hash: u64 = 14695981039346656037;

    for (0..TOTAL_SAMPLES) |i| {
        const dry = scene.nextSourceSamples();
        const params = scene.step(i);
        const lr = bank.processSample(
            dry,
            params.delay_samples,
            params.distance_gain,
            params.air_lp_alpha,
            params.pan_left,
            params.pan_right,
        );
        stereo_out[i * 2] = lr[0];
        stereo_out[i * 2 + 1] = lr[1];
    }

    // Copy tail window via bulk-memory @memcpy and hash quantized stereo frames
    @memcpy(&scratch_copy, stereo_out[TOTAL_SAMPLES * 2 - 256 .. TOTAL_SAMPLES * 2]);

    var i: usize = 0;
    while (i < TOTAL_SAMPLES * 2) : (i += 4) {
        const v: @Vector(4, f32) = stereo_out[i..][0..4].*;
        const scaled = v * @as(@Vector(4, f32), @splat(16384.0));
        const clamped = @min(@max(scaled, @as(@Vector(4, f32), @splat(-65535.0))), @as(@Vector(4, f32), @splat(65535.0)));
        const q: @Vector(4, i32) = @intFromFloat(clamped);
        inline for (0..4) |lane| {
            hash = fnv1a64(hash, @as(u32, @bitCast(q[lane])));
        }
    }

    // Mix tail window energy
    var tail_acc: @Vector(4, f32) = @splat(0.0);
    var k: usize = 0;
    while (k < 256) : (k += 4) {
        const t: @Vector(4, f32) = scratch_copy[k..][0..4].*;
        tail_acc += t * t;
    }
    const tail_q: i32 = std.math.lossyCast(i32, @reduce(.Add, tail_acc) * 1000.0);
    hash = fnv1a64(hash, @as(u32, @bitCast(tail_q)));

    return hash;
}
