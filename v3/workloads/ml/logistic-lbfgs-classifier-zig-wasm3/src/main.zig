const std = @import("std");
const logistic = @import("logistic.zig");
const lbfgs = @import("lbfgs.zig");

var heap_buf: [512 * 1024]u8 = undefined;

fn hashU32(h: *std.hash.XxHash64, v: u32) void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    h.update(&b);
}

fn hashF64Quant(h: *std.hash.XxHash64, v: f64) void {
    const q: i64 = @intFromFloat(v * 1048576.0 + (if (v >= 0.0) @as(f64, 0.5) else @as(f64, -0.5)));
    var b: [8]u8 = undefined;
    std.mem.writeInt(i64, &b, q, .little);
    h.update(&b);
}

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn randSigned(state: *u64) f64 {
    const r = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(r)) * (2.0 / 9007199254740992.0) - 1.0;
}

fn verifyFiniteDiffKat(alloc: std.mem.Allocator) !bool {
    const n: usize = 6;
    const d: usize = 4;
    const k: usize = 3;
    const x = try alloc.alloc(f64, n * d);
    const y = try alloc.alloc(u16, n);
    var rng: u64 = 0x1BF65_CA70_0001;
    for (0..n) |i| {
        y[i] = @intCast(i % k);
        for (0..d) |j| {
            x[i * d + j] = randSigned(&rng);
        }
    }
    const ds = logistic.Dataset{ .n_samples = n, .n_features = d, .n_classes = k, .x = x, .y = y };
    const p = logistic.paramCount(&ds);
    const params = try alloc.alloc(f64, p);
    const grad = try alloc.alloc(f64, p);
    const logits = try alloc.alloc(f64, k);

    for (0..p) |i| params[i] = 0.35 * randSigned(&rng);
    _ = logistic.evalObjectiveAndGrad(&ds, params, 0.05, grad, logits);

    const eps: f64 = 1.0e-6;
    for (0..p) |i| {
        const orig = params[i];
        params[i] = orig + eps;
        const fp = logistic.evalObjectiveAndGrad(&ds, params, 0.05, null, logits);
        params[i] = orig - eps;
        const fm = logistic.evalObjectiveAndGrad(&ds, params, 0.05, null, logits);
        params[i] = orig;

        const fd = (fp - fm) / (2.0 * eps);
        if (@abs(fd - grad[i]) > 1.0e-6) return false;
    }
    return true;
}

fn makeDataset(alloc: std.mem.Allocator, n: usize, d: usize, k: usize, seed: u64) !logistic.Dataset {
    const x = try alloc.alloc(f64, n * d);
    const y = try alloc.alloc(u16, n);
    var rng = seed;

    for (0..n) |i| {
        const cls = i % k;
        y[i] = @intCast(cls);
        const angle = @as(f64, @floatFromInt(cls)) * (6.283185307179586 / @as(f64, @floatFromInt(k)));
        for (0..d) |j| {
            const proto = 0.9 * @cos(angle + @as(f64, @floatFromInt(j)) * 0.42) +
                0.4 * @sin(angle * 2.0 - @as(f64, @floatFromInt(j)) * 0.25);
            x[i * d + j] = proto + 0.45 * randSigned(&rng);
        }
    }
    return .{ .n_samples = n, .n_features = d, .n_classes = k, .x = x, .y = y };
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const kat_ok = verifyFiniteDiffKat(alloc) catch return 0xDEAD0009;
    if (!kat_ok) return 0xDEAD000A;

    const n_train: usize = 360;
    const n_test: usize = 120;
    const d: usize = 24;
    const k: usize = 6;

    const train_ds = makeDataset(alloc, n_train, d, k, 0x1BF6_74A1_0001) catch return 0xDEAD000B;
    const test_ds = makeDataset(alloc, n_test, d, k, 0x1BF6_7E57_0002) catch return 0xDEAD000C;

    const p = logistic.paramCount(&train_ds);
    const params = alloc.alloc(f64, p) catch return 0xDEAD000D;
    @memset(params, 0.0);

    var loss_trace: [48]f64 = @splat(0.0);
    var rho_trace: [48]f64 = @splat(0.0);

    const res = lbfgs.optimizeLbfgs(
        alloc,
        &train_ds,
        params,
        0.015,
        10,
        45,
        1.0e-5,
        &loss_trace,
        &rho_trace,
    ) catch return 0xDEAD000E;

    // Verify optimization converged significantly and generalizes cleanly
    if (!(res.final_loss < res.initial_loss * 0.35)) return 0xDEAD000F;
    const train_acc = logistic.evalAccuracy(&train_ds, params);
    const test_acc = logistic.evalAccuracy(&test_ds, params);
    if (test_acc < 0.85) return 0xDEAD0010;

    var hasher = std.hash.XxHash64.init(0x1BF6_50F7_3AA0_2026);
    hashU32(&hasher, @intCast(res.iters));
    hashU32(&hasher, @intCast(res.total_evals));
    hashF64Quant(&hasher, res.initial_loss);
    hashF64Quant(&hasher, res.final_loss);
    hashF64Quant(&hasher, res.grad_norm);
    hashF64Quant(&hasher, train_acc);
    hashF64Quant(&hasher, test_acc);

    for (0..res.iters) |i| {
        hashF64Quant(&hasher, loss_trace[i]);
        hashF64Quant(&hasher, rho_trace[i]);
    }
    for (params) |w| {
        hashF64Quant(&hasher, w);
    }

    return hasher.final();
}
