const std = @import("std");
const powell = @import("powell.zig");

/// 1. Coupled 4D quadratic bowl: minimum 0.0 at x* = [1, 2, -1, 0.5]
fn objCoupledQuadratic(x: []const f64) f64 {
    const t = [4]f64{ 1.0, 2.0, -1.0, 0.5 };
    var d: [4]f64 = undefined;
    for (0..4) |i| d[i] = x[i] - t[i];
    // SPD Hessian with off-diagonal coupling
    var s: f64 = 0.0;
    for (0..4) |i| {
        s += (2.0 + @as(f64, @floatFromInt(i))) * d[i] * d[i];
        if (i + 1 < 4) {
            s += 0.8 * d[i] * d[i + 1];
        }
    }
    return s;
}

/// 2. 8D Powell Singular Function (two 4D blocks) -> minimum = 0 at origin
fn objPowellSingular(x: []const f64) f64 {
    var s: f64 = 0.0;
    var b: usize = 0;
    while (b + 4 <= x.len) : (b += 4) {
        const t1 = x[b] + 10.0 * x[b + 1];
        const t2 = x[b + 2] - x[b + 3];
        const t3 = x[b + 1] - 2.0 * x[b + 2];
        const t4 = x[b] - x[b + 3];
        s += t1 * t1 + 5.0 * t2 * t2 + t3 * t3 * t3 * t3 + 10.0 * t4 * t4 * t4 * t4;
    }
    return s;
}

/// 3. 12D Smooth Trigonometric + Coupled Black-Box Function
fn objTrigCoupled(x: []const f64) f64 {
    var s: f64 = 0.0;
    for (0..x.len) |i| {
        const target = 0.4 * @sin(0.5 * @as(f64, @floatFromInt(i + 1)));
        const d = x[i] - target;
        s += (1.0 + 0.15 * @as(f64, @floatFromInt(i))) * d * d + 0.3 * (1.0 - @cos(2.0 * d));
        if (i + 1 < x.len) {
            const c = x[i] - 0.5 * x[i + 1] - 0.1;
            s += 0.25 * c * c;
        }
    }
    return s;
}

fn roundU64(v: f64) u64 {
    const iv: i64 = @intFromFloat(@round(v));
    return @bitCast(iv);
}

pub fn runSuite() u64 {
    var words: [24]u64 = undefined;
    var w: usize = 0;

    // 1. Self-check: 4D coupled quadratic
    {
        const x0 = [4]f64{ -2.0, 4.0, 3.0, -3.0 };
        const st = powell.minimizePowell(4, &x0, objCoupledQuadratic, 40, 1e-10);
        if (st.f_min > 1e-7) return 0xDEAD0001;
        words[w] = roundU64(st.f_min * 1e9) ^ (@as(u64, st.evals) << 16) ^ st.dir_updates;
        w += 1;
        for (0..4) |i| {
            words[w] = roundU64(st.x[i] * 1e6);
            w += 1;
        }
    }

    // 2. 8D Powell Singular
    {
        const x0 = [8]f64{ 3.0, -1.0, 0.0, 1.0, -2.5, 0.8, 0.4, -1.2 };
        const st = powell.minimizePowell(8, &x0, objPowellSingular, 60, 1e-9);
        if (st.f_min > 1e-3) return 0xDEAD0002;
        words[w] = roundU64(st.f_min * 1e7) ^ (@as(u64, st.evals) << 16) ^ st.dir_updates;
        w += 1;
        for (0..4) |i| {
            words[w] = roundU64(st.x[i * 2] * 1e6);
            w += 1;
        }
    }

    // 3. 12D Smooth Trig Coupled
    {
        var x0: [12]f64 = undefined;
        for (0..12) |i| {
            x0[i] = -1.0 + 0.25 * @as(f64, @floatFromInt(i));
        }
        const st = powell.minimizePowell(12, &x0, objTrigCoupled, 50, 1e-8);
        words[w] = roundU64(st.f_min * 1e6) ^ (@as(u64, st.evals) << 16) ^ st.dir_updates;
        w += 1;
        for (0..4) |i| {
            words[w] = roundU64(st.x[i * 3] * 1e6);
            w += 1;
        }
    }

    return std.hash.XxHash64.hash(0x504F57454C4C3236, std.mem.sliceAsBytes(words[0..w]));
}
