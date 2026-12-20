const std = @import("std");
const irls = @import("robust_irls.zig");
const problems = @import("problems.zig");

var heap_buf: [262144]u8 align(16) = undefined;

fn fnv1a64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 1099511628211;
    return x;
}

fn hashParams(h_in: u64, params: []const f64) u64 {
    var h = h_in;
    for (params) |v| {
        // Quantize to 1e-4 via saturating f32->i32 SIMD vector to avoid tiny rounding drift
        const vf: @Vector(4, f32) = .{
            @floatCast(v * 10000.0),
            @floatCast(v * 10000.0),
            0.0,
            0.0,
        };
        const clamped = @min(@max(vf, @as(@Vector(4, f32), @splat(-2.0e9))), @as(@Vector(4, f32), @splat(2.0e9)));
        const qi: @Vector(4, i32) = @intFromFloat(clamped);
        h = fnv1a64(h, @as(u32, @bitCast(qi[0])));
    }
    return h;
}

fn paramL2Err(est: []const f64, truth: []const f64) f64 {
    var s: f64 = 0.0;
    for (est, truth) |a, b| {
        const d = a - b;
        s += d * d;
    }
    return @sqrt(s);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var ws = irls.Workspace.init(alloc, 160, 8) catch return 0xDEAD0001;
    var hasher = std.hash.XxHash64.init(0x9E3779B97F4A7C15);

    const estimators = [_]irls.Estimator{ .l2, .huber, .cauchy };

    // 1. 2D Camera Extrinsic + Radial Distortion with gross outliers
    {
        const cam = problems.CameraProblem.init(0x1111222233334444);
        var errs: [3]f64 = undefined;
        for (estimators, 0..) |est, ei| {
            var p = [_]f64{ 0.1, 0.0, 0.1, 0.0, 0.0, 0.0 };
            const res = irls.solveIRLS(&ws, &cam, problems.CameraProblem.eval, &p, cam.n_pts * 2, est, 35);
            errs[ei] = paramL2Err(&p, &cam.true_params);
            var buf: [4]u64 = .{
                res.iters,
                @as(u64, @intFromFloat(@round(res.final_loss * 1000.0))),
                @as(u64, @intFromFloat(@round(errs[ei] * 10000.0))),
                0,
            };
            hasher.update(std.mem.sliceAsBytes(&buf));
            hasher.update(std.mem.sliceAsBytes(&[_]u64{hashParams(14695981039346656037, &p)}));
        }
        // Verify robust Huber & Cauchy drastically beat L2 under gross outliers
        if (errs[1] >= errs[0] or errs[2] >= errs[0]) {
            return 0xDEAD0002;
        }
    }

    // 2. 3D Multilateration Range Localization with NLOS multipath outliers
    {
        const rng_prob = problems.RangeProblem.init(0x55AA3311CAFE0001);
        var errs: [3]f64 = undefined;
        for (estimators, 0..) |est, ei| {
            var p = [_]f64{ 0.5, 0.5, 0.5, 0.0 };
            const res = irls.solveIRLS(&ws, &rng_prob, problems.RangeProblem.eval, &p, rng_prob.n_anchors, est, 35);
            errs[ei] = paramL2Err(&p, &rng_prob.true_params);
            var buf: [3]u64 = .{
                res.iters,
                @as(u64, @intFromFloat(@round(res.final_loss * 1000.0))),
                @as(u64, @intFromFloat(@round(errs[ei] * 10000.0))),
            };
            hasher.update(std.mem.sliceAsBytes(&buf));
            hasher.update(std.mem.sliceAsBytes(&[_]u64{hashParams(14695981039346656037, &p)}));
        }
        if (errs[1] >= errs[0] or errs[2] >= errs[0]) {
            return 0xDEAD0003;
        }
    }

    // 3. Dual-Exponential Sensor Decay Fit with impulse outliers
    {
        const dec_prob = problems.DecayProblem.init(0xDEADBEEF12345678);
        var errs: [3]f64 = undefined;
        for (estimators, 0..) |est, ei| {
            var p = [_]f64{ 0.1, 1.8, 1.0, 0.8, 0.2 };
            const res = irls.solveIRLS(&ws, &dec_prob, problems.DecayProblem.eval, &p, dec_prob.n_samples, est, 40);
            errs[ei] = paramL2Err(&p, &dec_prob.true_params);
            var buf: [3]u64 = .{
                res.iters,
                @as(u64, @intFromFloat(@round(res.final_loss * 1000.0))),
                @as(u64, @intFromFloat(@round(errs[ei] * 10000.0))),
            };
            hasher.update(std.mem.sliceAsBytes(&buf));
            hasher.update(std.mem.sliceAsBytes(&[_]u64{hashParams(14695981039346656037, &p)}));
        }
        if (errs[1] >= errs[0] or errs[2] >= errs[0]) {
            return 0xDEAD0004;
        }
    }

    return hasher.final();
}
