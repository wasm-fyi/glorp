const std = @import("std");
const qr_ols = @import("qr_ols.zig");
const factors = @import("factors.zig");

var g_heap: [256 * 1024]u8 = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn quantizeF64(x: f64) u64 {
    const q: i64 = @intFromFloat(@round(x * 1_000_000.0));
    return @bitCast(q);
}

fn verifyQrKat(alloc: std.mem.Allocator) !bool {
    const t: usize = 64;
    const x = try alloc.alloc(f64, t * qr_ols.K_FACTORS);
    const y = try alloc.alloc(f64, t);
    const scratch = try alloc.alloc(f64, t);
    const q_col = try alloc.alloc(f64, t);
    const basis = try alloc.alloc(f64, t);

    factors.generateFactorMatrix(x, t, 0xCAFEBABE_0001);
    var qr = try qr_ols.QrFactorization.init(alloc, t);
    if (!qr.factorize(x)) return false;

    // 1. Check Q^T Q == I_6 on the first 6 columns
    for (0..qr_ols.K_FACTORS) |c| {
        @memset(basis, 0.0);
        basis[c] = 1.0;
        qr.applyQ(basis, q_col);
        qr.applyQt(q_col, scratch);
        for (0..qr_ols.K_FACTORS) |r| {
            const expected: f64 = if (r == c) 1.0 else 0.0;
            if (@abs(scratch[r] - expected) > 1e-11) return false;
        }
    }

    // 2. Exact noiseless recovery of known 5-factor beta vector
    const true_beta = [qr_ols.K_FACTORS]f64{ 0.00025, 1.15, 0.42, -0.38, 0.65, -0.19 };
    for (0..t) |row| {
        var acc: f64 = 0.0;
        for (0..qr_ols.K_FACTORS) |c| acc += x[row * qr_ols.K_FACTORS + c] * true_beta[c];
        y[row] = acc;
    }
    const res = qr_ols.solveOls(&qr, x, y, scratch);
    for (0..qr_ols.K_FACTORS) |c| {
        if (@abs(res.beta[c] - true_beta[c]) > 1e-10) return false;
    }
    if (res.max_normal_eq_err > 1e-11) return false;
    if (res.r_squared < 0.999999) return false;

    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap);
    const alloc = fba.allocator();

    if (!(verifyQrKat(alloc) catch return 0xDEAD_0001)) {
        return 0xDEAD_0002;
    }

    var h: u64 = 14695981039346656037;
    const t_full: usize = 504;
    const t_roll: usize = 126;

    fba.reset();
    const x_full = alloc.alloc(f64, t_full * qr_ols.K_FACTORS) catch return 0xDEAD_0003;
    const y_full = alloc.alloc(f64, t_full) catch return 0xDEAD_0003;
    const scratch = alloc.alloc(f64, t_full) catch return 0xDEAD_0003;

    factors.generateFactorMatrix(x_full, t_full, 0x2026_1218_0301);
    var qr_full = qr_ols.QrFactorization.init(alloc, t_full) catch return 0xDEAD_0004;
    if (!qr_full.factorize(x_full)) return 0xDEAD_0005;

    const fund_styles = [_][qr_ols.K_FACTORS]f64{
        .{ 0.00018, 1.02, 0.55, 0.68, 0.25, 0.30 }, // Small Value
        .{ 0.00022, 1.18, -0.25, -0.62, 0.15, -0.35 }, // Large Growth
        .{ 0.00030, 0.92, -0.10, 0.15, 0.78, 0.42 }, // Quality Compounder
        .{ -0.00008, 1.35, 0.85, -0.20, -0.45, -0.30 }, // High-Beta Small Spec
        .{ 0.00015, 0.05, 0.30, 0.45, 0.40, 0.25 }, // Market-Neutral Factor
        .{ 0.00006, 0.72, -0.35, 0.32, 0.52, 0.48 }, // Defensive Dividend
        .{ 0.00012, 1.00, 0.02, 0.01, -0.01, 0.02 }, // Core Index Plus
        .{ 0.00027, 0.88, 0.40, 0.48, 0.60, 0.18 }, // Multi-Factor Tilt
    };

    var qr_roll = qr_ols.QrFactorization.init(alloc, t_roll) catch return 0xDEAD_0007;

    for (fund_styles, 0..) |tb, f_idx| {
        const idio = 0.0022 + 0.0004 * @as(f64, @floatFromInt(f_idx));
        factors.generatePortfolioReturns(x_full, y_full, t_full, tb, idio, 0x9000_0000 + @as(u64, f_idx) * 131);
        const res = qr_ols.solveOls(&qr_full, x_full, y_full, scratch);
        if (res.max_normal_eq_err > 1e-10) return 0xDEAD_0006;

        for (0..qr_ols.K_FACTORS) |k| {
            h = fnv64(h, quantizeF64(res.beta[k]));
            h = fnv64(h, quantizeF64(res.t_stat[k]));
            h = fnv64(h, quantizeF64(res.t_stat_hc1[k]));
        }
        h = fnv64(h, quantizeF64(res.r_squared));
        h = fnv64(h, quantizeF64(res.adj_r_squared));
        h = fnv64(h, quantizeF64(res.annualized_alpha));
        h = fnv64(h, quantizeF64(res.info_ratio));

        // Rolling 126-day window factor decomposition (stride 63 days)
        var win_start: usize = 0;
        while (win_start + t_roll <= t_full) : (win_start += 63) {
            const x_slice = x_full[win_start * qr_ols.K_FACTORS .. (win_start + t_roll) * qr_ols.K_FACTORS];
            const y_slice = y_full[win_start .. win_start + t_roll];
            if (!qr_roll.factorize(x_slice)) return 0xDEAD_0008;
            const r_res = qr_ols.solveOls(&qr_roll, x_slice, y_slice, scratch[0..t_roll]);
            h = fnv64(h, quantizeF64(r_res.beta[1])); // Mkt-RF
            h = fnv64(h, quantizeF64(r_res.beta[3])); // HML
            h = fnv64(h, quantizeF64(r_res.r_squared));
        }
    }

    return h;
}
