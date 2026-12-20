const std = @import("std");
const syrk = @import("syrk.zig");

var heap_buf: [512 * 1024]u8 align(16) = undefined;

fn fillMatrix(dst: []f64, n: usize, k: usize, seed: u64) void {
    var s = seed;
    for (0..n) |i| {
        for (0..k) |j| {
            s +%= 0x9e3779b97f4a7c15;
            var z = s;
            z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
            z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
            z ^= (z >> 31);
            const u = @as(f64, @floatFromInt(z >> 11)) * (1.0 / @as(f64, @floatFromInt(@as(u64, 1) << 53)));
            dst[i * k + j] = (u - 0.5) * 1.6 + 0.25 * @sin(@as(f64, @floatFromInt(i + j)) * 0.17);
        }
    }
}

fn runSyrkCase(
    alloc: std.mem.Allocator,
    n: usize,
    k: usize,
    alpha: f64,
    beta: f64,
    seed: u64,
    hasher: *std.hash.XxHash64,
) void {
    const a = alloc.alloc(f64, n * k) catch unreachable;
    const c = alloc.alloc(f64, n * n) catch unreachable;
    const scratch = alloc.create(syrk.PanelScratch) catch unreachable;

    fillMatrix(a, n, k, seed);

    // Initialize lower triangle with non-zero matrix, upper triangle with sentinel -999.0
    for (0..n) |i| {
        for (0..n) |j| {
            if (i >= j) {
                c[i * n + j] = if (i == j) 1.25 else 0.03 * @cos(@as(f64, @floatFromInt(i - j)));
            } else {
                c[i * n + j] = -999.0;
            }
        }
    }

    var trace_before: f64 = 0.0;
    for (0..n) |i| trace_before += c[i * n + i];

    syrk.syrkLowerBlocked(n, k, alpha, a, beta, c, scratch);

    // Verify strict upper triangle was untouched and check trace identity:
    // tr(C_after) == alpha * ||A||_F^2 + beta * tr(C_before)
    var upper_ok: u64 = 1;
    var trace_after: f64 = 0.0;
    for (0..n) |i| {
        trace_after += c[i * n + i];
        for (0..n) |j| {
            if (i >= j) {
                const q: i64 = @intFromFloat(@round(c[i * n + j] * 1_000_000_000.0));
                hasher.update(std.mem.asBytes(&q));
            } else if (c[i * n + j] != -999.0) {
                upper_ok = 0;
            }
        }
    }

    const expected_trace = alpha * syrk.frobeniusSqSimd(a) + beta * trace_before;
    const trace_err_q: i64 = @intFromFloat(@round(@abs(trace_after - expected_trace) * 1e12));
    hasher.update(std.mem.asBytes(&upper_ok));
    hasher.update(std.mem.asBytes(&trace_err_q));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0x5A2C_71E4_2026_0001);

    runSyrkCase(alloc, 96, 64, 1.35, 0.0, 0xCAFEBABE11112222, &hasher);
    fba.reset();

    runSyrkCase(alloc, 80, 112, 0.75, 0.45, 0xDEADBEEF33334444, &hasher);
    fba.reset();

    return hasher.final();
}
