const std = @import("std");
const csc = @import("csc.zig");

pub const RuizScaling = struct {
    c: f64,
    c_inv: f64,
    D: [csc.MAX_N]f64,
    D_inv: [csc.MAX_N]f64,
    E: [csc.MAX_M]f64,
    E_inv: [csc.MAX_M]f64,
};

/// Modified Ruiz equilibration scaling (OSQP style) for P, q, A, l, u.
pub fn equilibrate(
    P: *csc.CscMatrix,
    q: []f64,
    A: *csc.CscMatrix,
    l: []f64,
    u: []f64,
    iters: usize,
    scaling: *RuizScaling,
    p_tmp: []f64,
) void {
    const n = P.n;
    const m = A.m;

    scaling.c = 1.0;
    scaling.c_inv = 1.0;
    for (0..n) |i| {
        scaling.D[i] = 1.0;
        scaling.D_inv[i] = 1.0;
    }
    for (0..m) |i| {
        scaling.E[i] = 1.0;
        scaling.E_inv[i] = 1.0;
    }

    var d_step: [csc.MAX_N]f64 = @splat(1.0);
    var e_step: [csc.MAX_M]f64 = @splat(1.0);

    for (0..iters) |_| {
        @memset(d_step[0..n], 0.0);
        @memset(e_step[0..m], 0.0);

        // Column norms of P (symmetric upper tri) and A
        for (0..n) |col| {
            var max_col: f64 = 0.0;
            for (P.p[col]..P.p[col + 1]) |idx| {
                const row = P.i[idx];
                const av = @abs(P.x[idx]);
                if (av > max_col) max_col = av;
                if (row < col and av > d_step[row]) d_step[row] = av;
            }
            for (A.p[col]..A.p[col + 1]) |idx| {
                const row = A.i[idx];
                const av = @abs(A.x[idx]);
                if (av > max_col) max_col = av;
                if (av > e_step[row]) e_step[row] = av;
            }
            if (max_col > d_step[col]) d_step[col] = max_col;
        }

        // Sqrt and guard small norms
        for (0..n) |i| {
            d_step[i] = if (d_step[i] < 1e-6) 1.0 else 1.0 / @sqrt(d_step[i]);
            scaling.D[i] *= d_step[i];
            scaling.D_inv[i] = 1.0 / scaling.D[i];
        }
        for (0..m) |i| {
            e_step[i] = if (e_step[i] < 1e-6) 1.0 else 1.0 / @sqrt(e_step[i]);
            scaling.E[i] *= e_step[i];
            scaling.E_inv[i] = 1.0 / scaling.E[i];
        }

        // Scale P <- D_step * P * D_step, q <- D_step * q, A <- E_step * A * D_step
        for (0..n) |col| {
            const dc = d_step[col];
            q[col] *= dc;
            for (P.p[col]..P.p[col + 1]) |idx| {
                P.x[idx] *= dc * d_step[P.i[idx]];
            }
            for (A.p[col]..A.p[col + 1]) |idx| {
                A.x[idx] *= dc * e_step[A.i[idx]];
            }
        }

        // Cost scaling c
        var avg_p_norm: f64 = 0.0;
        for (0..n) |col| {
            p_tmp[col] = 0.0;
            for (P.p[col]..P.p[col + 1]) |idx| {
                const av = @abs(P.x[idx]);
                if (av > p_tmp[col]) p_tmp[col] = av;
                if (P.i[idx] < col and av > p_tmp[P.i[idx]]) p_tmp[P.i[idx]] = av;
            }
        }
        for (0..n) |i| avg_p_norm += p_tmp[i];
        avg_p_norm /= @as(f64, @floatFromInt(n));

        var q_inf: f64 = 0.0;
        for (0..n) |i| {
            const av = @abs(q[i]);
            if (av > q_inf) q_inf = av;
        }
        const inf_norm = @max(avg_p_norm, q_inf);
        const c_step = if (inf_norm < 1e-6) 1.0 else @max(1e-4, @min(1e4, 1.0 / inf_norm));
        scaling.c *= c_step;
        scaling.c_inv = 1.0 / scaling.c;

        for (0..n) |i| q[i] *= c_step;
        for (0..P.nnz()) |idx| P.x[idx] *= c_step;
    }

    // Scale bounds l <- E * l, u <- E * u using SIMD
    var i: usize = 0;
    while (i + 4 <= m) : (i += 4) {
        const ve: @Vector(4, f64) = scaling.E[i..][0..4].*;
        const vl: @Vector(4, f64) = l[i..][0..4].*;
        const vu: @Vector(4, f64) = u[i..][0..4].*;
        l[i..][0..4].* = vl * ve;
        u[i..][0..4].* = vu * ve;
    }
    while (i < m) : (i += 1) {
        l[i] *= scaling.E[i];
        u[i] *= scaling.E[i];
    }
}
