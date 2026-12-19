const std = @import("std");
const cheb = @import("cheb.zig");

var heap_buf: [768 * 1024]u8 align(16) = undefined;

fn mix64(h: u64, v: u64) u64 {
    var x = (h ^ v) *% 1099511628211;
    x ^= x >> 29;
    return x;
}

fn quantizeF64(v: f64, scale: f64) u64 {
    var s = v * scale;
    if (s > 4e15) s = 4e15;
    if (s < -4e15) s = -4e15;
    const q: i64 = @intFromFloat(s);
    return @bitCast(q);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const sp = cheb.ChebyshevSpace.init(alloc, 31) catch return 0;

    var hasher = std.hash.XxHash64.init(0x9E3779B97F4A7C15);
    var acc: u64 = 0xcbf29ce484222325;

    // 1. Solve Orr-Sommerfeld 4th-order spectral BVP at two Reynolds regimes
    const os_cases = [_]struct { re: f64, alpha: f64, cr: f64, ci: f64 }{
        .{ .re = 500.0, .alpha = 1.0, .cr = 0.25, .ci = -0.02 },
        .{ .re = 5772.0, .alpha = 1.02056, .cr = 0.264, .ci = 0.001 },
    };

    for (os_cases) |c| {
        const os = cheb.solveOrrSommerfeld(alloc, &sp, c.re, c.alpha, c.cr, c.ci) catch return 0;
        acc = mix64(acc, quantizeF64(os.centerline_re, 1e9));
        acc = mix64(acc, quantizeF64(os.centerline_im, 1e9));
        acc = mix64(acc, quantizeF64(os.spectral_decay, 1e12));
        for (0..sp.m) |k| {
            const qre = quantizeF64(os.re_modes[k], 1e9);
            const qim = quantizeF64(os.im_modes[k], 1e9);
            hasher.update(std.mem.asBytes(&qre));
            hasher.update(std.mem.asBytes(&qim));
        }
    }

    // 2. Solve nonlinear Bratu BVP via Chebyshev-Tau Newton-Kantorovich
    const lambdas = [_]f64{ 0.35, 0.70, 0.85 };
    for (lambdas) |lam| {
        const br = cheb.solveBratuNonlinear(alloc, &sp, lam) catch return 0;
        acc = mix64(acc, br.iters);
        acc = mix64(acc, quantizeF64(br.midpoint_u, 1e11));
        acc = mix64(acc, @as(u64, if (br.final_res < 1e-11) 1 else 0));
        for (0..sp.m) |k| {
            const q = quantizeF64(br.modes[k], 1e10);
            hasher.update(std.mem.asBytes(&q));
        }
    }

    return mix64(acc, hasher.final());
}
