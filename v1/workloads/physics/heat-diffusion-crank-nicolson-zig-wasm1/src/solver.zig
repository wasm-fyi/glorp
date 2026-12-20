const std = @import("std");
const grid_mod = @import("grid.zig");
const ThermalGrid = grid_mod.ThermalGrid;
const NX = grid_mod.NX;
const NY = grid_mod.NY;
const NZ = grid_mod.NZ;
const N_CELLS = grid_mod.N_CELLS;

const Vec4 = @Vector(4, f32);

/// Applies the 7-point anisotropic diffusion operator L(T) at cell (x,y,z),
/// writing the Crank-Nicolson explicit RHS:
///   b = C * T^n + 0.5 * dt * (L(T^n) - robin_h * (T^n - T_amb)) + dt * (Q_src + robin_h * T_amb_rhs)
/// Let flux operator F(T) = L(T) - robin_h * T + robin_h * T_amb.
/// Crank-Nicolson:
///   (C - 0.5 * dt * (L - robin_h)) T^{n+1} = (C + 0.5 * dt * (L - robin_h)) T^n + dt * (Q_src + robin_h * T_amb)
pub fn assembleCrankNicolsonRhs(g: *ThermalGrid, dt: f32, source_scale: f32) void {
    const half_dt = 0.5 * dt;
    const plane = NX * NY;

    for (0..NZ) |z| {
        for (0..NY) |y| {
            const row = (z * NY + y) * NX;
            for (0..NX) |x| {
                const i = row + x;
                const tc = g.temp[i];
                var lap: f32 = 0.0;

                if (x > 0) lap += g.ax[i - 1] * (g.temp[i - 1] - tc);
                if (x + 1 < NX) lap += g.ax[i] * (g.temp[i + 1] - tc);
                if (y > 0) lap += g.ay[i - NX] * (g.temp[i - NX] - tc);
                if (y + 1 < NY) lap += g.ay[i] * (g.temp[i + NX] - tc);
                if (z > 0) lap += g.az[i - plane] * (g.temp[i - plane] - tc);
                if (z + 1 < NZ) lap += g.az[i] * (g.temp[i + plane] - tc);

                const rh = g.robin_h[i];
                const lhs_diag_base = g.cap[i] + half_dt * (
                    (if (x > 0) g.ax[i - 1] else 0.0) +
                    (if (x + 1 < NX) g.ax[i] else 0.0) +
                    (if (y > 0) g.ay[i - NX] else 0.0) +
                    (if (y + 1 < NY) g.ay[i] else 0.0) +
                    (if (z > 0) g.az[i - plane] else 0.0) +
                    (if (z + 1 < NZ) g.az[i] else 0.0) +
                    rh
                );
                g.diag_inv[i] = 1.0 / lhs_diag_base;
                g.rhs[i] = g.cap[i] * tc + half_dt * (lap - rh * tc) +
                    dt * (g.q_src[i] * source_scale + rh * g.t_amb);
            }
        }
    }
}

/// Solves (C - 0.5 * dt * (L - robin_h)) T = rhs via Red-Black SOR sweeps.
pub fn solveRedBlackSor(g: *ThermalGrid, dt: f32, omega: f32, iters: usize) void {
    const half_dt = 0.5 * dt;
    const plane = NX * NY;
    const one_minus_omega = 1.0 - omega;

    for (0..iters) |_| {
        inline for (0..2) |color| {
            for (0..NZ) |z| {
                for (0..NY) |y| {
                    const row = (z * NY + y) * NX;
                    const start_x: usize = (y + z + color) & 1;
                    var x: usize = start_x;
                    while (x < NX) : (x += 2) {
                        const i = row + x;
                        var off_diag_sum: f32 = 0.0;
                        if (x > 0) off_diag_sum += g.ax[i - 1] * g.temp[i - 1];
                        if (x + 1 < NX) off_diag_sum += g.ax[i] * g.temp[i + 1];
                        if (y > 0) off_diag_sum += g.ay[i - NX] * g.temp[i - NX];
                        if (y + 1 < NY) off_diag_sum += g.ay[i] * g.temp[i + NX];
                        if (z > 0) off_diag_sum += g.az[i - plane] * g.temp[i - plane];
                        if (z + 1 < NZ) off_diag_sum += g.az[i] * g.temp[i + plane];

                        const t_gs = (g.rhs[i] + half_dt * off_diag_sum) * g.diag_inv[i];
                        g.temp[i] = one_minus_omega * g.temp[i] + omega * t_gs;
                    }
                }
            }
        }
    }
}

/// Applies the symmetric positive-definite Crank-Nicolson operator A * v into out.
/// Vectorizes interior X-rows with SIMD128 @Vector(4, f32).
fn applyOperatorA(g: *const ThermalGrid, dt: f32, v: []const f32, out: []f32) void {
    const half_dt = 0.5 * dt;
    const hdt_v: Vec4 = @splat(half_dt);
    const plane = NX * NY;

    for (0..NZ) |z| {
        for (0..NY) |y| {
            const row = (z * NY + y) * NX;
            // Left boundary x = 0
            {
                const i = row;
                var sum = v[i] * g.cap[i] + half_dt * g.robin_h[i] * v[i];
                sum += half_dt * g.ax[i] * (v[i] - v[i + 1]);
                if (y > 0) sum += half_dt * g.ay[i - NX] * (v[i] - v[i - NX]);
                if (y + 1 < NY) sum += half_dt * g.ay[i] * (v[i] - v[i + NX]);
                if (z > 0) sum += half_dt * g.az[i - plane] * (v[i] - v[i - plane]);
                if (z + 1 < NZ) sum += half_dt * g.az[i] * (v[i] - v[i + plane]);
                out[i] = sum;
            }

            // Interior x = 1 .. NX-3 via SIMD128 4-wide chunks
            var x: usize = 1;
            while (x + 4 <= NX - 1) : (x += 4) {
                const i = row + x;
                const vc: Vec4 = v[i..][0..4].*;
                const cap_v: Vec4 = g.cap[i..][0..4].*;
                const rh_v: Vec4 = g.robin_h[i..][0..4].*;

                const ax_l: Vec4 = g.ax[i - 1 ..][0..4].*;
                const ax_r: Vec4 = g.ax[i..][0..4].*;
                const v_l: Vec4 = v[i - 1 ..][0..4].*;
                const v_r: Vec4 = v[i + 1 ..][0..4].*;

                var flux: Vec4 = ax_l * (vc - v_l) + ax_r * (vc - v_r);

                if (y > 0) {
                    const ay_d: Vec4 = g.ay[i - NX ..][0..4].*;
                    const v_d: Vec4 = v[i - NX ..][0..4].*;
                    flux += ay_d * (vc - v_d);
                }
                if (y + 1 < NY) {
                    const ay_u: Vec4 = g.ay[i..][0..4].*;
                    const v_u: Vec4 = v[i + NX ..][0..4].*;
                    flux += ay_u * (vc - v_u);
                }
                if (z > 0) {
                    const az_b: Vec4 = g.az[i - plane ..][0..4].*;
                    const v_b: Vec4 = v[i - plane ..][0..4].*;
                    flux += az_b * (vc - v_b);
                }
                if (z + 1 < NZ) {
                    const az_f: Vec4 = g.az[i..][0..4].*;
                    const v_f: Vec4 = v[i + plane ..][0..4].*;
                    flux += az_f * (vc - v_f);
                }

                const res = vc * cap_v + hdt_v * (rh_v * vc + flux);
                out[i..][0..4].* = res;
            }

            // Remaining tail x .. NX-1
            while (x < NX) : (x += 1) {
                const i = row + x;
                var sum = v[i] * g.cap[i] + half_dt * g.robin_h[i] * v[i];
                if (x > 0) sum += half_dt * g.ax[i - 1] * (v[i] - v[i - 1]);
                if (x + 1 < NX) sum += half_dt * g.ax[i] * (v[i] - v[i + 1]);
                if (y > 0) sum += half_dt * g.ay[i - NX] * (v[i] - v[i - NX]);
                if (y + 1 < NY) sum += half_dt * g.ay[i] * (v[i] - v[i + NX]);
                if (z > 0) sum += half_dt * g.az[i - plane] * (v[i] - v[i - plane]);
                if (z + 1 < NZ) sum += half_dt * g.az[i] * (v[i] - v[i + plane]);
                out[i] = sum;
            }
        }
    }
}

fn dotSimd4(a: []const f32, b: []const f32) f64 {
    var acc: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= N_CELLS) : (i += 4) {
        const va: Vec4 = a[i..][0..4].*;
        const vb: Vec4 = b[i..][0..4].*;
        acc += va * vb;
    }
    return @as(f64, acc[0]) + @as(f64, acc[1]) + @as(f64, acc[2]) + @as(f64, acc[3]);
}

/// Jacobi-Preconditioned Conjugate Gradient solver with SIMD128 vectorization.
pub fn solvePcg(g: *ThermalGrid, dt: f32, max_iters: usize, tol_rel: f64) usize {
    applyOperatorA(g, dt, g.temp, g.ap);

    var rz_old: f64 = 0.0;
    var rhs_norm_sq: f64 = 0.0;
    var i: usize = 0;
    while (i + 4 <= N_CELLS) : (i += 4) {
        const rhs_v: Vec4 = g.rhs[i..][0..4].*;
        const ap_v: Vec4 = g.ap[i..][0..4].*;
        const dinv_v: Vec4 = g.diag_inv[i..][0..4].*;
        const r_v = rhs_v - ap_v;
        const z_v = r_v * dinv_v;
        g.r[i..][0..4].* = r_v;
        g.z[i..][0..4].* = z_v;
        g.p[i..][0..4].* = z_v;
    }
    rz_old = dotSimd4(g.r, g.z);
    rhs_norm_sq = dotSimd4(g.rhs, g.rhs);
    const stop_thresh = tol_rel * tol_rel * rhs_norm_sq;

    var iter: usize = 0;
    while (iter < max_iters) : (iter += 1) {
        const r_sq = dotSimd4(g.r, g.r);
        if (r_sq <= stop_thresh or rz_old <= 1e-24) break;

        applyOperatorA(g, dt, g.p, g.ap);
        const p_ap = dotSimd4(g.p, g.ap);
        if (p_ap <= 1e-24) break;

        const alpha: f32 = @floatCast(rz_old / p_ap);
        const alpha_v: Vec4 = @splat(alpha);

        var k: usize = 0;
        while (k + 4 <= N_CELLS) : (k += 4) {
            const p_v: Vec4 = g.p[k..][0..4].*;
            const ap_v: Vec4 = g.ap[k..][0..4].*;
            const t_v: Vec4 = g.temp[k..][0..4].*;
            const r_v: Vec4 = g.r[k..][0..4].*;
            const dinv_v: Vec4 = g.diag_inv[k..][0..4].*;

            const new_r = r_v - alpha_v * ap_v;
            g.temp[k..][0..4].* = t_v + alpha_v * p_v;
            g.r[k..][0..4].* = new_r;
            g.z[k..][0..4].* = new_r * dinv_v;
        }

        const rz_new = dotSimd4(g.r, g.z);
        const beta: f32 = @floatCast(rz_new / rz_old);
        const beta_v: Vec4 = @splat(beta);

        k = 0;
        while (k + 4 <= N_CELLS) : (k += 4) {
            const z_v: Vec4 = g.z[k..][0..4].*;
            const p_v: Vec4 = g.p[k..][0..4].*;
            g.p[k..][0..4].* = z_v + beta_v * p_v;
        }
        rz_old = rz_new;
    }
    return iter;
}
