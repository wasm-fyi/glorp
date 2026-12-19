const std = @import("std");
const dataset = @import("dataset.zig");
const smo = @import("smo.zig");

var arena_buf: [512 * 1024]u8 align(16) = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const ds = alloc.create(dataset.Dataset) catch unreachable;
    const solver = alloc.create(smo.SmoSolver) catch unreachable;

    dataset.generateManifold(ds, 0xCAFEBABE98765432);

    var hasher = std.hash.Fnv1a_64.init();

    const configs = [_]struct { c: f32, gamma: f32 }{
        .{ .c = 2.5, .gamma = 0.45 },
        .{ .c = 10.0, .gamma = 0.90 },
    };

    for (configs) |cfg| {
        solver.initInPlace(ds, cfg.c, cfg.gamma, 1e-3);
        const res = solver.solve(ds, 2500);

        hasher.update(std.mem.asBytes(&res.iterations));
        hasher.update(std.mem.asBytes(&res.support_vectors));
        hasher.update(std.mem.asBytes(&res.bounded_sv));
        hasher.update(std.mem.asBytes(&res.cache_hits));
        hasher.update(std.mem.asBytes(&res.cache_misses));

        const bias_q: i32 = @intFromFloat(std.math.clamp(res.bias * 10000.0, -1e6, 1e6));
        const obj_q: i32 = @intFromFloat(std.math.clamp(res.dual_obj * 1000.0, -1e6, 1e6));
        hasher.update(std.mem.asBytes(&bias_q));
        hasher.update(std.mem.asBytes(&obj_q));

        // Evaluate RBF decision function on test manifold in batches of 4 with SIMD quantize
        var test_correct: u32 = 0;
        var idx: usize = 0;
        while (idx < dataset.N_TEST) : (idx += 4) {
            var margins: @Vector(4, f32) = undefined;
            inline for (0..4) |lane| {
                const m = solver.decisionValue(ds, &ds.x_test[idx + lane]);
                margins[lane] = m;
                const pred: f32 = if (m >= 0.0) 1.0 else -1.0;
                if (pred == ds.y_test[idx + lane]) test_correct += 1;
            }
            const scaled = @min(
                @max(margins * @as(@Vector(4, f32), @splat(1024.0)), @as(@Vector(4, f32), @splat(-1e6))),
                @as(@Vector(4, f32), @splat(1e6)),
            );
            const q: @Vector(4, i32) = @intFromFloat(scaled);
            const q_arr: [4]i32 = q;
            hasher.update(std.mem.asBytes(&q_arr));
        }
        hasher.update(std.mem.asBytes(&test_correct));
    }

    return hasher.final();
}
