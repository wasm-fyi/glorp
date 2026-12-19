const std = @import("std");
const tape_mod = @import("tape.zig");
const models = @import("models.zig");
const WengertTape = tape_mod.WengertTape;
const Vec2 = tape_mod.Vec2;

inline fn fnv1a64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn f64Bits(x: f64) u64 {
    const b: u64 = @bitCast(x);
    return if (b == 0x8000000000000000) 0 else b;
}

export fn benchmark() u64 {
    var arena_buf: [512 * 1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var tape = WengertTape.init(alloc, 2048) catch return 0xDEAD0001;

    var rng: u64 = 0x243f6a8885a308d3;
    var weights: [17]Vec2 = undefined;
    var w_nodes: [17]u32 = undefined;
    for (&weights) |*w| {
        const r0 = splitmix64(&rng);
        const r1 = splitmix64(&rng);
        const v0 = @as(f64, @floatFromInt(@as(i32, @intCast(r0 & 0xFF)) - 128)) * 0.005;
        const v1 = @as(f64, @floatFromInt(@as(i32, @intCast(r1 & 0xFF)) - 128)) * 0.005;
        w.* = Vec2{ v0, v1 };
    }

    var h: u64 = 14695981039346656037;
    const lr = Vec2{ 0.04, 0.04 };

    // 1. Central finite-difference gradient check on step 0
    {
        const x0 = Vec2{ 0.75, -0.45 };
        const x1 = Vec2{ -0.60, 0.85 };
        const tgt = Vec2{ 0.42, -0.31 };
        const root = models.evalMlpLoss(&tape, &weights, &w_nodes, x0, x1, tgt);
        tape.backward(root);
        tape.snapshotGrads();

        const ad_g = tape.grads[w_nodes[0]][0];
        const eps: f64 = 1e-6;
        weights[0][0] += eps;
        const r_p = models.evalMlpLoss(&tape, &weights, &w_nodes, x0, x1, tgt);
        const fp = tape.nodes[r_p].primal[0];
        weights[0][0] -= 2.0 * eps;
        const r_m = models.evalMlpLoss(&tape, &weights, &w_nodes, x0, x1, tgt);
        const fm = tape.nodes[r_m].primal[0];
        weights[0][0] += eps;

        const fd_g = (fp - fm) / (2.0 * eps);
        const err = @abs(ad_g - fd_g);
        if (err > 1e-5) return 0xDEAD0002;
        h = fnv1a64(h, f64Bits(ad_g));
    }

    // 2. Run 32 mini-batch f64x2 reverse-mode AD training steps
    for (0..32) |step| {
        const s = @as(f64, @floatFromInt(step)) * 0.125;
        const x0 = Vec2{ @sin(s), @cos(s * 0.7) };
        const x1 = Vec2{ @cos(s * 0.5), @sin(s * 1.3) };
        const tgt = Vec2{ 0.35 * @sin(s + 0.4), -0.35 * @cos(s - 0.2) };

        const root = models.evalMlpLoss(&tape, &weights, &w_nodes, x0, x1, tgt);
        tape.backward(root);
        h = fnv1a64(h, f64Bits(tape.nodes[root].primal[0]));

        for (&weights, 0..) |*w, idx| {
            w.* -= lr * tape.grads[w_nodes[idx]];
        }
    }

    // 3. Differentiable physics trajectory sensitivities via f64x2 Wengert tape
    var th0 = Vec2{ 0.9, -1.1 };
    var om0 = Vec2{ 0.15, 0.25 };
    for (0..16) |_| {
        const res = models.evalPendulumTrajectory(&tape, th0, om0);
        tape.backward(res.root);
        const g_th = tape.grads[res.th_node];
        const g_om = tape.grads[res.om_node];
        h = fnv1a64(h, f64Bits(tape.nodes[res.root].primal[0]));
        h = fnv1a64(h, f64Bits(g_th[0]));
        h = fnv1a64(h, f64Bits(g_om[1]));
        th0 -= Vec2{ 0.02, 0.02 } * g_th;
        om0 -= Vec2{ 0.02, 0.02 } * g_om;
    }

    for (weights) |w| {
        h = fnv1a64(h, f64Bits(w[0]));
        h = fnv1a64(h, f64Bits(w[1]));
    }
    return h;
}
