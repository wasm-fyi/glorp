const std = @import("std");

pub const NUM_CLASSES: usize = 5; // 0: Blank, 1: A, 2: C, 3: G, 4: T
pub const NEG_INF: f32 = -1.0e30;

/// Computes log(exp(a) + exp(b)) stably without overflow/underflow.
pub inline fn logSumExp2(a: f32, b: f32) f32 {
    if (a <= NEG_INF * 0.5) return b;
    if (b <= NEG_INF * 0.5) return a;
    if (a >= b) {
        return a + @as(f32, @floatCast(@log(1.0 + @exp(@as(f64, b - a)))));
    } else {
        return b + @as(f32, @floatCast(@log(1.0 + @exp(@as(f64, a - b)))));
    }
}

/// Computes SIMD128 log-softmax over 5 CTC class logits (padded to 8-lane SIMD vector).
pub fn logSoftmax5Simd(logits: [NUM_CLASSES]f32) [NUM_CLASSES]f32 {
    const v = @Vector(8, f32){
        logits[0], logits[1], logits[2], logits[3],
        logits[4], NEG_INF,   NEG_INF,   NEG_INF,
    };
    const max_val = @reduce(.Max, v);
    const vmax: @Vector(8, f32) = @splat(max_val);
    const shifted = v - vmax;

    var sum_exp: f64 = 0.0;
    inline for (0..NUM_CLASSES) |i| {
        sum_exp += @exp(@as(f64, shifted[i]));
    }
    const log_z: f32 = @floatCast(@log(sum_exp));
    const vlogz: @Vector(8, f32) = @splat(log_z);
    const res = shifted - vlogz;

    return .{ res[0], res[1], res[2], res[3], res[4] };
}

/// Batch SIMD128 saturating float-to-int quantization for Phred Q-scores & log-probs.
pub inline fn quantizeQuadI32(vals: @Vector(4, f32)) [4]i32 {
    const clamped = @min(@max(vals, @as(@Vector(4, f32), @splat(-2147483520.0))), @as(@Vector(4, f32), @splat(2147483520.0)));
    const iv: @Vector(4, i32) = @intFromFloat(clamped);
    return .{ iv[0], iv[1], iv[2], iv[3] };
}
