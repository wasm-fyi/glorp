const std = @import("std");

pub const OnlineStats = struct {
    max_val: f32,
    denom: f32,
};

/// Fast deterministic range-reduced expf polynomial approximation in SIMD4
/// (matches standard expf closely for negative x <= 0 used in max-shifted softmax).
inline fn fastExpNegVec4(x: @Vector(4, f32)) @Vector(4, f32) {
    // Clamp below -88 to avoid subnormals/underflow noise
    const v_min: @Vector(4, f32) = @splat(-88.0);
    const xc = @max(x, v_min);
    const log2e: @Vector(4, f32) = @splat(1.4426950408889634);
    const ln2_hi: @Vector(4, f32) = @splat(0.693145751953125);
    const ln2_lo: @Vector(4, f32) = @splat(1.4286068203094172e-6);

    const fx = @round(xc * log2e);
    const n_int: @Vector(4, i32) = @intFromFloat(fx);

    // r = xc - fx * ln2
    const r = @mulAdd(@Vector(4, f32), -fx, ln2_lo, @mulAdd(@Vector(4, f32), -fx, ln2_hi, xc));

    // Degree-5 Taylor/Horner polynomial for exp(r) on [-ln2/2, ln2/2]
    const c5: @Vector(4, f32) = @splat(1.0 / 120.0);
    const c4: @Vector(4, f32) = @splat(1.0 / 24.0);
    const c3: @Vector(4, f32) = @splat(1.0 / 6.0);
    const c2: @Vector(4, f32) = @splat(0.5);
    const c1: @Vector(4, f32) = @splat(1.0);

    var p = @mulAdd(@Vector(4, f32), c5, r, c4);
    p = @mulAdd(@Vector(4, f32), p, r, c3);
    p = @mulAdd(@Vector(4, f32), p, r, c2);
    p = @mulAdd(@Vector(4, f32), p, r, c1);
    p = @mulAdd(@Vector(4, f32), p, r, c1);

    // Scale by 2^n via IEEE-754 exponent bit injection (n >= -126)
    const exp_bits: @Vector(4, i32) = (n_int + @as(@Vector(4, i32), @splat(127))) << @as(@Vector(4, u5), @splat(23));
    const scale: @Vector(4, f32) = @bitCast(exp_bits);
    const zero_mask = xc <= @as(@Vector(4, f32), @splat(-87.5));
    return @select(f32, zero_mask, @as(@Vector(4, f32), @splat(0.0)), p * scale);
}

/// Pass 1 + Pass 2 + Pass 3: Classic numerically stable 2-pass max-shifted softmax.
pub fn softmaxTwoPass(logits: []const f32, probs_out: []f32, inv_temp: f32) OnlineStats {
    const n = logits.len;
    const v_temp: @Vector(4, f32) = @splat(inv_temp);

    var v_max: @Vector(4, f32) = @splat(-std.math.inf(f32));
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: @Vector(4, f32) = logits[i..][0..4].*;
        v_max = @max(v_max, vx * v_temp);
    }
    var m = @reduce(.Max, v_max);
    while (i < n) : (i += 1) {
        const x = logits[i] * inv_temp;
        if (x > m) m = x;
    }

    const vm: @Vector(4, f32) = @splat(m);
    var v_sum: @Vector(4, f32) = @splat(0.0);
    i = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: @Vector(4, f32) = logits[i..][0..4].*;
        const e = fastExpNegVec4(@mulAdd(@Vector(4, f32), vx, v_temp, -vm));
        probs_out[i..][0..4].* = e;
        v_sum += e;
    }
    var sum = @reduce(.Add, v_sum);
    while (i < n) : (i += 1) {
        const diff = logits[i] * inv_temp - m;
        const e: f32 = if (diff <= -87.5) 0.0 else @exp(diff);
        probs_out[i] = e;
        sum += e;
    }

    const inv_z = 1.0 / sum;
    const v_inv_z: @Vector(4, f32) = @splat(inv_z);
    i = 0;
    while (i + 4 <= n) : (i += 4) {
        const vp: @Vector(4, f32) = probs_out[i..][0..4].*;
        probs_out[i..][0..4].* = vp * v_inv_z;
    }
    while (i < n) : (i += 1) {
        probs_out[i] *= inv_z;
    }

    return .{ .max_val = m, .denom = sum };
}

/// Fused 1-pass Online Safe Softmax (Milakov & Gimelshein) computing `(max_val, denom)`
/// in a single streaming scan over 64-element blocks, then writing normalized
/// probabilities and log-softmax logits.
pub fn softmaxOnlineLogSoftmax(
    logits: []const f32,
    probs_out: []f32,
    log_probs_out: []f32,
    inv_temp: f32,
) OnlineStats {
    const n = logits.len;
    const v_temp: @Vector(4, f32) = @splat(inv_temp);
    var m: f32 = -std.math.inf(f32);
    var d: f32 = 0.0;

    // 1-pass tiled online reduction (block size = 64)
    const block_size: usize = 64;
    var b_start: usize = 0;
    while (b_start < n) : (b_start += block_size) {
        const b_end = @min(b_start + block_size, n);
        var v_bmax: @Vector(4, f32) = @splat(-std.math.inf(f32));
        var k = b_start;
        while (k + 4 <= b_end) : (k += 4) {
            const vx: @Vector(4, f32) = logits[k..][0..4].*;
            v_bmax = @max(v_bmax, vx * v_temp);
        }
        var bmax = @reduce(.Max, v_bmax);
        while (k < b_end) : (k += 1) {
            const x = logits[k] * inv_temp;
            if (x > bmax) bmax = x;
        }

        const m_new = @max(m, bmax);
        if (d > 0.0 and m_new > m) {
            const delta = m - m_new;
            d *= if (delta <= -87.5) 0.0 else @exp(delta);
        }
        m = m_new;

        const vm: @Vector(4, f32) = @splat(m);
        var v_bsum: @Vector(4, f32) = @splat(0.0);
        k = b_start;
        while (k + 4 <= b_end) : (k += 4) {
            const vx: @Vector(4, f32) = logits[k..][0..4].*;
            const e = fastExpNegVec4(@mulAdd(@Vector(4, f32), vx, v_temp, -vm));
            v_bsum += e;
        }
        var bsum = @reduce(.Add, v_bsum);
        while (k < b_end) : (k += 1) {
            const diff = logits[k] * inv_temp - m;
            bsum += if (diff <= -87.5) 0.0 else @exp(diff);
        }
        d += bsum;
    }

    const log_z = m + @log(d);
    const v_log_z: @Vector(4, f32) = @splat(log_z);

    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: @Vector(4, f32) = logits[i..][0..4].*;
        const lp = @mulAdd(@Vector(4, f32), vx, v_temp, -v_log_z);
        log_probs_out[i..][0..4].* = lp;
        probs_out[i..][0..4].* = fastExpNegVec4(lp);
    }
    while (i < n) : (i += 1) {
        const lp = logits[i] * inv_temp - log_z;
        log_probs_out[i] = lp;
        probs_out[i] = if (lp <= -87.5) 0.0 else @exp(lp);
    }

    return .{ .max_val = m, .denom = d };
}
