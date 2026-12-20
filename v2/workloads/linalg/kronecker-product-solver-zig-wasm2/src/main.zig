const std = @import("std");
const kron = @import("kron.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;

fn quantizeBytes(hasher: *std.hash.Fnv1a_64, vals: []const f64, scale: f64, stride: usize) void {
    var i: usize = 0;
    while (i < vals.len) : (i += stride) {
        const v = vals[i];
        const q: i64 = @intFromFloat(@round(v * scale));
        const bytes: [8]u8 = @bitCast(q);
        hasher.update(&bytes);
    }
}

/// KAT: explicitly construct the dense (m*n) x (m*n) Kronecker matrix (A kron B) for m=3, n=4
/// and verify the factored solver matches the brute-force 12x12 LU solution to < 1e-12.
fn verifyExplicitKroneckerKAT(hasher: *std.hash.Fnv1a_64, alloc: std.mem.Allocator) bool {
    const m: usize = 3;
    const n: usize = 4;
    const A = [_]f64{
        4.0, -1.2, 0.3,
        0.5, 3.5, -0.8,
        -0.2, 0.6, 5.0,
    };
    const B = [_]f64{
        3.0, -0.5, 0.1, 0.0,
        -0.4, 4.2, -0.7, 0.2,
        0.2, -0.6, 3.8, -0.5,
        0.0, 0.3, -0.4, 4.5,
    };
    var C: [n * m]f64 = undefined;
    for (0..n) |i| {
        for (0..m) |j| {
            C[i * m + j] = @sin(0.5 * @as(f64, @floatFromInt(i + 1))) + 0.3 * @as(f64, @floatFromInt(j + 1));
        }
    }

    var X_factored: [n * m]f64 = undefined;
    kron.solveKroneckerFactored(m, n, &A, &B, &C, &X_factored, alloc) catch return false;

    // Build explicit (m*n) x (m*n) matrix K = A kron B using column-major vec ordering
    // (row = col_a*n + row_b, col = j_a*n + j_b)
    const mn = m * n;
    var K: [mn * mn]f64 = undefined;
    var rhs_vec: [mn]f64 = undefined;
    var piv: [mn]usize = undefined;
    var tmp: [mn]f64 = undefined;
    for (0..m) |ia| {
        for (0..n) |ib| {
            const row = ia * n + ib;
            rhs_vec[row] = C[ib * m + ia];
            for (0..m) |ja| {
                for (0..n) |jb| {
                    const col = ja * n + jb;
                    K[row * mn + col] = A[ia * m + ja] * B[ib * n + jb];
                }
            }
        }
    }
    kron.factorLU(mn, &K, &piv) catch return false;
    kron.solveLUColumns(mn, 1, &K, &piv, &rhs_vec, &tmp);

    for (0..m) |ja| {
        for (0..n) |ib| {
            const expected = rhs_vec[ja * n + ib];
            const got = X_factored[ib * m + ja];
            if (@abs(expected - got) > 1e-12) return false;
        }
    }
    quantizeBytes(hasher, &X_factored, 1e9, 1);
    return true;
}

fn buildFactor(dim: usize, shift: f64, phase: f64, out: []f64) void {
    for (0..dim) |i| {
        const fi = @as(f64, @floatFromInt(i + 1));
        for (0..dim) |j| {
            if (i == j) {
                out[i * dim + j] = shift + 0.12 * @cos(phase * fi);
            } else {
                const dist = @as(f64, @floatFromInt(if (i > j) i - j else j - i));
                out[i * dim + j] = 0.55 * @sin(phase * fi - 0.31 * @as(f64, @floatFromInt(j + 1))) / (1.0 + 0.8 * dist * dist);
            }
        }
    }
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();
    var hasher = std.hash.Fnv1a_64.init();

    if (!verifyExplicitKroneckerKAT(&hasher, alloc)) {
        return 0xDEAD6001;
    }

    const Cases = [_]struct { m: usize, n: usize, p1: f64, p2: f64 }{
        .{ .m = 28, .n = 28, .p1 = 0.37, .p2 = 0.53 }, // 784 x 784 system
        .{ .m = 40, .n = 32, .p1 = 0.29, .p2 = 0.41 }, // 1280 x 1280 system
        .{ .m = 24, .n = 48, .p1 = 0.43, .p2 = 0.19 }, // 1152 x 1152 system
    };

    for (Cases) |tc| {
        const A = alloc.alloc(f64, tc.m * tc.m) catch return 0xDEAD6002;
        const B = alloc.alloc(f64, tc.n * tc.n) catch return 0xDEAD6002;
        const C = alloc.alloc(f64, tc.n * tc.m) catch return 0xDEAD6002;
        const X = alloc.alloc(f64, tc.n * tc.m) catch return 0xDEAD6002;

        buildFactor(tc.m, 4.5, tc.p1, A);
        buildFactor(tc.n, 5.2, tc.p2, B);
        for (0..tc.n) |i| {
            for (0..tc.m) |j| {
                C[i * tc.m + j] = @cos(0.17 * @as(f64, @floatFromInt(i + 1)) + 0.23 * @as(f64, @floatFromInt(j + 1)));
            }
        }

        kron.solveKroneckerFactored(tc.m, tc.n, A, B, C, X, alloc) catch return 0xDEAD6003;
        const rel = kron.relativeResidual(tc.m, tc.n, A, B, X, C, alloc) catch return 0xDEAD6004;
        if (rel > 1e-11) return 0xDEAD6005;

        quantizeBytes(&hasher, X, 1e8, 3);
    }

    return hasher.final();
}
