const std = @import("std");
const csc = @import("csc.zig");
const ruiz = @import("ruiz.zig");
const qdldl = @import("qdldl.zig");

pub const OsqpResult = struct {
    obj_val: f64,
    prim_res: f64,
    dual_res: f64,
    iters: u32,
    rho_updates: u32,
    converged: bool,
    x: [csc.MAX_N]f64,
    y: [csc.MAX_M]f64,
};

pub const OsqpWorkspace = struct {
    // Working scaled matrices
    p_p: [csc.MAX_N + 1]usize,
    p_i: [csc.MAX_P_NNZ]usize,
    p_x: [csc.MAX_P_NNZ]f64,

    a_p: [csc.MAX_N + 1]usize,
    a_i: [csc.MAX_A_NNZ]usize,
    a_x: [csc.MAX_A_NNZ]f64,

    kkt_p: [csc.MAX_KKT_N + 1]usize,
    kkt_i: [csc.MAX_KKT_NNZ]usize,
    kkt_x: [csc.MAX_KKT_NNZ]f64,
    rho_kkt_idx: [csc.MAX_M]usize,

    q: [csc.MAX_N]f64,
    l: [csc.MAX_M]f64,
    u: [csc.MAX_M]f64,

    // Unscaled copies for residual checks
    q_orig: [csc.MAX_N]f64,
    l_orig: [csc.MAX_M]f64,
    u_orig: [csc.MAX_M]f64,
    p_orig_x: [csc.MAX_P_NNZ]f64,
    a_orig_x: [csc.MAX_A_NNZ]f64,

    x: [csc.MAX_N]f64,
    z: [csc.MAX_M]f64,
    y: [csc.MAX_M]f64,
    x_tilde: [csc.MAX_N]f64,
    z_tilde: [csc.MAX_M]f64,
    z_prev: [csc.MAX_M]f64,

    rho_vec: [csc.MAX_M]f64,
    rhs: [csc.MAX_KKT_N]f64,
    px: [csc.MAX_N]f64,
    ax: [csc.MAX_M]f64,
    aty: [csc.MAX_N]f64,

    scaling: ruiz.RuizScaling,
    ldl: qdldl.QdldlWorkspace,
};

fn vecInfNorm(v: []const f64) f64 {
    var m: f64 = 0.0;
    var i: usize = 0;
    while (i + 4 <= v.len) : (i += 4) {
        const vec: @Vector(4, f64) = v[i..][0..4].*;
        const vv = @abs(vec);
        const r = @reduce(.Max, vv);
        if (r > m) m = r;
    }
    while (i < v.len) : (i += 1) {
        const av = @abs(v[i]);
        if (av > m) m = av;
    }
    return m;
}

fn isEqualityRow(l_val: f64, u_val: f64) bool {
    return (u_val - l_val) < 1e-7;
}

pub fn solveQp(
    ws: *OsqpWorkspace,
    n: usize,
    m: usize,
    P_in: *const csc.CscMatrix,
    q_in: []const f64,
    A_in: *const csc.CscMatrix,
    l_in: []const f64,
    u_in: []const f64,
    max_iters: u32,
    eps_abs: f64,
    eps_rel: f64,
    res: *OsqpResult,
) void {
    const p_nnz = P_in.nnz();
    const a_nnz = A_in.nnz();

    @memcpy(ws.p_p[0 .. n + 1], P_in.p[0 .. n + 1]);
    @memcpy(ws.p_i[0..p_nnz], P_in.i[0..p_nnz]);
    @memcpy(ws.p_x[0..p_nnz], P_in.x[0..p_nnz]);
    @memcpy(ws.p_orig_x[0..p_nnz], P_in.x[0..p_nnz]);

    @memcpy(ws.a_p[0 .. n + 1], A_in.p[0 .. n + 1]);
    @memcpy(ws.a_i[0..a_nnz], A_in.i[0..a_nnz]);
    @memcpy(ws.a_x[0..a_nnz], A_in.x[0..a_nnz]);
    @memcpy(ws.a_orig_x[0..a_nnz], A_in.x[0..a_nnz]);

    @memcpy(ws.q[0..n], q_in[0..n]);
    @memcpy(ws.q_orig[0..n], q_in[0..n]);
    @memcpy(ws.l[0..m], l_in[0..m]);
    @memcpy(ws.l_orig[0..m], l_in[0..m]);
    @memcpy(ws.u[0..m], u_in[0..m]);
    @memcpy(ws.u_orig[0..m], u_in[0..m]);

    var P = csc.CscMatrix{ .m = n, .n = n, .p = ws.p_p[0 .. n + 1], .i = ws.p_i[0..p_nnz], .x = ws.p_x[0..p_nnz] };
    var A = csc.CscMatrix{ .m = m, .n = n, .p = ws.a_p[0 .. n + 1], .i = ws.a_i[0..a_nnz], .x = ws.a_x[0..a_nnz] };

    // 1. Ruiz equilibration
    ruiz.equilibrate(&P, ws.q[0..n], &A, ws.l[0..m], ws.u[0..m], 10, &ws.scaling, ws.px[0..n]);

    // 2. Initialize ADMM state & rho_vec (higher penalty on equality constraints)
    const sigma: f64 = 1e-6;
    const alpha: f64 = 1.6;
    var rho_base: f64 = 0.1;

    @memset(ws.x[0..n], 0.0);
    @memset(ws.z[0..m], 0.0);
    @memset(ws.y[0..m], 0.0);

    for (0..m) |i| {
        ws.rho_vec[i] = if (isEqualityRow(ws.l[i], ws.u[i])) rho_base * 1000.0 else rho_base;
    }

    // 3. Assemble KKT and run symbolic + numeric LDL^T once
    var K = csc.CscMatrix{
        .m = n + m,
        .n = n + m,
        .p = ws.kkt_p[0 .. n + m + 1],
        .i = &ws.kkt_i,
        .x = &ws.kkt_x,
    };
    csc.assembleKkt(&P, &A, sigma, ws.rho_vec[0..m], &K, ws.rho_kkt_idx[0..m]);
    _ = ws.ldl.etreeAnalysis(&K);
    _ = ws.ldl.factorize(&K, n);

    res.iters = 0;
    res.rho_updates = 0;
    res.converged = false;

    const P_orig = csc.CscMatrix{ .m = n, .n = n, .p = ws.p_p[0 .. n + 1], .i = ws.p_i[0..p_nnz], .x = ws.p_orig_x[0..p_nnz] };
    const A_orig = csc.CscMatrix{ .m = m, .n = n, .p = ws.a_p[0 .. n + 1], .i = ws.a_i[0..a_nnz], .x = ws.a_orig_x[0..a_nnz] };

    var iter: u32 = 1;
    while (iter <= max_iters) : (iter += 1) {
        res.iters = iter;
        @memcpy(ws.z_prev[0..m], ws.z[0..m]);

        // KKT RHS: [ sigma * x - q; z - y / rho ]
        for (0..n) |i| {
            ws.rhs[i] = sigma * ws.x[i] - ws.q[i];
        }
        for (0..m) |i| {
            ws.rhs[n + i] = ws.z[i] - ws.y[i] / ws.rho_vec[i];
        }

        // Solve KKT system reusing cached LDL^T
        ws.ldl.solve(ws.rhs[0 .. n + m]);

        // Recover x_tilde = rhs[0..n], z_tilde = z + (rhs[n..n+m] - y) / rho
        @memcpy(ws.x_tilde[0..n], ws.rhs[0..n]);
        for (0..m) |i| {
            ws.z_tilde[i] = ws.z[i] + (ws.rhs[n + i] - ws.y[i]) / ws.rho_vec[i];
        }

        // Over-relaxed x update (SIMD)
        var k: usize = 0;
        const v_alpha: @Vector(4, f64) = @splat(alpha);
        const v_one_m_a: @Vector(4, f64) = @splat(1.0 - alpha);
        while (k + 4 <= n) : (k += 4) {
            const vxt: @Vector(4, f64) = ws.x_tilde[k..][0..4].*;
            const vx: @Vector(4, f64) = ws.x[k..][0..4].*;
            ws.x[k..][0..4].* = v_alpha * vxt + v_one_m_a * vx;
        }
        while (k < n) : (k += 1) {
            ws.x[k] = alpha * ws.x_tilde[k] + (1.0 - alpha) * ws.x[k];
        }

        // Over-relaxed z_hat, box projection onto [l, u], and dual update y (SIMD)
        var j: usize = 0;
        while (j + 4 <= m) : (j += 4) {
            const vzt: @Vector(4, f64) = ws.z_tilde[j..][0..4].*;
            const vzp: @Vector(4, f64) = ws.z_prev[j..][0..4].*;
            const vy: @Vector(4, f64) = ws.y[j..][0..4].*;
            const vrho: @Vector(4, f64) = ws.rho_vec[j..][0..4].*;
            const vl: @Vector(4, f64) = ws.l[j..][0..4].*;
            const vu: @Vector(4, f64) = ws.u[j..][0..4].*;

            const z_hat = v_alpha * vzt + v_one_m_a * vzp;
            const z_unc = z_hat + vy / vrho;
            const z_new = @min(@max(z_unc, vl), vu);
            ws.z[j..][0..4].* = z_new;
            ws.y[j..][0..4].* = vy + vrho * (z_hat - z_new);
        }
        while (j < m) : (j += 1) {
            const z_hat = alpha * ws.z_tilde[j] + (1.0 - alpha) * ws.z_prev[j];
            const z_unc = z_hat + ws.y[j] / ws.rho_vec[j];
            const z_new = @min(@max(z_unc, ws.l[j]), ws.u[j]);
            ws.z[j] = z_new;
            ws.y[j] += ws.rho_vec[j] * (z_hat - z_new);
        }

        // Check convergence & adapt rho every 25 iterations
        if ((iter % 25) == 0 or iter == max_iters) {
            // Unscale primal/dual vectors
            for (0..n) |i| res.x[i] = ws.scaling.D[i] * ws.x[i];
            for (0..m) |i| res.y[i] = ws.scaling.c_inv * ws.scaling.E[i] * ws.y[i];

            csc.matvec(&A_orig, res.x[0..n], ws.ax[0..m]);
            csc.symMatvec(&P_orig, res.x[0..n], ws.px[0..n]);
            csc.matvecT(&A_orig, res.y[0..m], ws.aty[0..n]);

            // Primal residual: violation of l <= A_orig x <= u
            var prim_norm: f64 = 0.0;
            var ax_norm: f64 = 0.0;
            var z_unscaled_norm: f64 = 0.0;
            for (0..m) |i| {
                const axi = ws.ax[i];
                const zi = ws.scaling.E_inv[i] * ws.z[i];
                const proj = @min(@max(axi, ws.l_orig[i]), ws.u_orig[i]);
                const rp = @abs(axi - proj);
                if (rp > prim_norm) prim_norm = rp;
                if (@abs(axi) > ax_norm) ax_norm = @abs(axi);
                if (@abs(zi) > z_unscaled_norm) z_unscaled_norm = @abs(zi);
            }

            // Dual residual: ||P x + q + A^T y||_inf
            var dual_norm: f64 = 0.0;
            for (0..n) |i| {
                const rd = @abs(ws.px[i] + ws.q_orig[i] + ws.aty[i]);
                if (rd > dual_norm) dual_norm = rd;
            }

            const prim_tol = eps_abs + eps_rel * @max(ax_norm, z_unscaled_norm);
            const dual_tol = eps_abs + eps_rel * @max(
                vecInfNorm(ws.px[0..n]),
                @max(vecInfNorm(ws.aty[0..n]), vecInfNorm(ws.q_orig[0..n])),
            );

            res.prim_res = prim_norm;
            res.dual_res = dual_norm;

            if (prim_norm <= prim_tol and dual_norm <= dual_tol) {
                res.converged = true;
                break;
            }

            // OSQP adaptive rho update based on normalized residual ratio
            const norm_p = prim_norm / @max(@max(ax_norm, z_unscaled_norm), 1e-8);
            const norm_d = dual_norm / @max(@max(vecInfNorm(ws.px[0..n]), @max(vecInfNorm(ws.aty[0..n]), vecInfNorm(ws.q_orig[0..n]))), 1e-8);
            const ratio = @sqrt(@max(norm_p, 1e-12) / @max(norm_d, 1e-12));
            const rho_cand = @max(1e-5, @min(1e5, rho_base * ratio));

            if (rho_cand > 4.0 * rho_base or rho_cand < 0.25 * rho_base) {
                rho_base = rho_cand;
                for (0..m) |i| {
                    ws.rho_vec[i] = if (isEqualityRow(ws.l[i], ws.u[i])) rho_base * 1000.0 else rho_base;
                    K.x[ws.rho_kkt_idx[i]] = -1.0 / ws.rho_vec[i];
                }
                _ = ws.ldl.factorize(&K, n);
                res.rho_updates += 1;
            }
        }
    }

    res.obj_val = csc.quadObjective(&P_orig, ws.q_orig[0..n], res.x[0..n], ws.px[0..n]);
}
