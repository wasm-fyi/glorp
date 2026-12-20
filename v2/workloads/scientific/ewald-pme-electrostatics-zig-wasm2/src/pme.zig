const std = @import("std");
const bspline = @import("bspline.zig");
const fft3d = @import("fft3d.zig");
const erfc_real = @import("erfc_real.zig");

pub const PmeResult = struct {
    e_real: f64,
    e_recip: f64,
    e_self: f64,
    e_total: f64,
    net_fx: f64,
    net_fy: f64,
    net_fz: f64,
};

pub fn solvePme(
    comptime spline_order: usize,
    alloc: std.mem.Allocator,
    particles: []const erfc_real.Particle,
    box_l: f64,
    grid_n: usize,
    alpha: f64,
    r_cut: f64,
    fx: []f64,
    fy: []f64,
    fz: []f64,
) !PmeResult {
    @memset(fx, 0.0);
    @memset(fy, 0.0);
    @memset(fz, 0.0);

    const n3 = grid_n * grid_n * grid_n;
    const grid_re = try alloc.alloc(f64, n3);
    defer alloc.free(grid_re);
    const grid_im = try alloc.alloc(f64, n3);
    defer alloc.free(grid_im);
    @memset(grid_re, 0.0);
    @memset(grid_im, 0.0);

    const grid_f: f64 = @floatFromInt(grid_n);
    const scale_coord = grid_f / box_l;

    // 1. Spread charges onto 3D mesh using Cardinal B-splines
    for (particles) |p| {
        const sx = @mod(p.x, box_l) * scale_coord;
        const sy = @mod(p.y, box_l) * scale_coord;
        const sz = @mod(p.z, box_l) * scale_coord;

        const ix0: isize = @intFromFloat(@floor(sx));
        const iy0: isize = @intFromFloat(@floor(sy));
        const iz0: isize = @intFromFloat(@floor(sz));

        const ux = sx - @as(f64, @floatFromInt(ix0));
        const uy = sy - @as(f64, @floatFromInt(iy0));
        const uz = sz - @as(f64, @floatFromInt(iz0));

        var wx: [spline_order]f64 = undefined;
        var wy: [spline_order]f64 = undefined;
        var wz: [spline_order]f64 = undefined;
        var dw_tmp: [spline_order]f64 = undefined;

        bspline.evalBSplineExact(spline_order, ux, &wx, &dw_tmp);
        bspline.evalBSplineExact(spline_order, uy, &wy, &dw_tmp);
        bspline.evalBSplineExact(spline_order, uz, &wz, &dw_tmp);

        const gn_i: isize = @intCast(grid_n);
        for (0..spline_order) |kx| {
            // Shift index so M_p(u + kx) lands at grid point ix0 - kx + 1 (per Essmann Eq. 4.2)
            const gx: usize = @intCast(@mod(ix0 - @as(isize, @intCast(kx)) + gn_i, gn_i));
            const qx = p.q * wx[kx];
            for (0..spline_order) |ky| {
                const gy: usize = @intCast(@mod(iy0 - @as(isize, @intCast(ky)) + gn_i, gn_i));
                const qxy = qx * wy[ky];
                for (0..spline_order) |kz| {
                    const gz: usize = @intCast(@mod(iz0 - @as(isize, @intCast(kz)) + gn_i, gn_i));
                    grid_re[(gx * grid_n + gy) * grid_n + gz] += qxy * wz[kz];
                }
            }
        }
    }

    // 2. Forward 3D FFT of charge mesh Q -> F(Q)
    try fft3d.fft3d(alloc, grid_re, grid_im, grid_n, false);

    // 3. Reciprocal-space Green's function convolution & E_recip accumulation
    const b2 = try alloc.alloc(f64, grid_n);
    defer alloc.free(b2);
    bspline.computeSplineModuliExact(spline_order, grid_n, b2);

    const vol = box_l * box_l * box_l;
    const pi_over_alpha_l = std.math.pi / (alpha * box_l);
    const pref = 1.0 / (2.0 * std.math.pi * vol);
    var e_recip: f64 = 0.0;

    for (0..grid_n) |mx_u| {
        const mx: isize = if (mx_u <= grid_n / 2) @intCast(mx_u) else @as(isize, @intCast(mx_u)) - @as(isize, @intCast(grid_n));
        const mx2: f64 = @floatFromInt(mx * mx);
        const bx2 = b2[mx_u];
        for (0..grid_n) |my_u| {
            const my: isize = if (my_u <= grid_n / 2) @intCast(my_u) else @as(isize, @intCast(my_u)) - @as(isize, @intCast(grid_n));
            const my2: f64 = @floatFromInt(my * my);
            const bxy2 = bx2 * b2[my_u];
            for (0..grid_n) |mz_u| {
                const idx = (mx_u * grid_n + my_u) * grid_n + mz_u;
                if (mx_u == 0 and my_u == 0 and mz_u == 0) {
                    grid_re[idx] = 0.0;
                    grid_im[idx] = 0.0;
                    continue;
                }
                const mz: isize = if (mz_u <= grid_n / 2) @intCast(mz_u) else @as(isize, @intCast(mz_u)) - @as(isize, @intCast(grid_n));
                const m2 = mx2 + my2 + @as(f64, @floatFromInt(mz * mz));
                const m_scaled2 = m2 / (box_l * box_l);
                const arg = m2 * pi_over_alpha_l * pi_over_alpha_l;
                const g_val = (@exp(-arg) / (std.math.pi * vol * m_scaled2)) * bxy2 * b2[mz_u];

                const qr = grid_re[idx];
                const qi = grid_im[idx];
                e_recip += 0.5 * g_val * (qr * qr + qi * qi);

                grid_re[idx] = qr * g_val;
                grid_im[idx] = qi * g_val;
            }
        }
    }
    _ = pref;

    // 4. Inverse 3D FFT -> real-space smoothed electrostatic potential (theta * Q)
    // Note: in our fft1dStrided, inverse FFT multiplies by 1/N per axis (1/N^3 total),
    // whereas in continuous DFT F(Q) = sum Q*exp(-2pi i k.r), and theta(r) = sum G * F(Q) * exp(+2pi i k.r).
    // Since fft3d(..., inverse=true) divides by N^3, multiply back by N^3 = n3!
    try fft3d.fft3d(alloc, grid_re, grid_im, grid_n, true);
    const n3_f: f64 = @floatFromInt(n3);
    for (0..n3) |i| {
        grid_re[i] *= n3_f;
    }

    // 5. Force interpolation via analytical B-spline derivatives
    const gn_i: isize = @intCast(grid_n);
    for (particles, 0..) |p, pi| {
        const sx = @mod(p.x, box_l) * scale_coord;
        const sy = @mod(p.y, box_l) * scale_coord;
        const sz = @mod(p.z, box_l) * scale_coord;

        const ix0: isize = @intFromFloat(@floor(sx));
        const iy0: isize = @intFromFloat(@floor(sy));
        const iz0: isize = @intFromFloat(@floor(sz));

        const ux = sx - @as(f64, @floatFromInt(ix0));
        const uy = sy - @as(f64, @floatFromInt(iy0));
        const uz = sz - @as(f64, @floatFromInt(iz0));

        var wx: [spline_order]f64 = undefined;
        var wy: [spline_order]f64 = undefined;
        var wz: [spline_order]f64 = undefined;
        var dwx: [spline_order]f64 = undefined;
        var dwy: [spline_order]f64 = undefined;
        var dwz: [spline_order]f64 = undefined;

        bspline.evalBSplineExact(spline_order, ux, &wx, &dwx);
        bspline.evalBSplineExact(spline_order, uy, &wy, &dwy);
        bspline.evalBSplineExact(spline_order, uz, &wz, &dwz);

        var gx_acc: f64 = 0.0;
        var gy_acc: f64 = 0.0;
        var gz_acc: f64 = 0.0;

        for (0..spline_order) |kx| {
            const gx: usize = @intCast(@mod(ix0 - @as(isize, @intCast(kx)) + gn_i, gn_i));
            for (0..spline_order) |ky| {
                const gy: usize = @intCast(@mod(iy0 - @as(isize, @intCast(ky)) + gn_i, gn_i));
                for (0..spline_order) |kz| {
                    const gz: usize = @intCast(@mod(iz0 - @as(isize, @intCast(kz)) + gn_i, gn_i));
                    const phi = grid_re[(gx * grid_n + gy) * grid_n + gz];
                    gx_acc += dwx[kx] * wy[ky] * wz[kz] * phi;
                    gy_acc += wx[kx] * dwy[ky] * wz[kz] * phi;
                    gz_acc += wx[kx] * wy[ky] * dwz[kz] * phi;
                }
            }
        }

        // Since M_p(s - grid_k) uses -u, d/dx = +scale_coord * d/du -> F = -q * grad(Phi)
        // Wait: in step 1, index was ix0 - kx, so argument inside M_p is (sx - ix0 + kx) = u + kx.
        // Increasing x increases u, so d/dx = +scale_coord * d/du. Thus F = -q * scale_coord * grad_u(Phi).
        fx[pi] -= p.q * scale_coord * gx_acc;
        fy[pi] -= p.q * scale_coord * gy_acc;
        fz[pi] -= p.q * scale_coord * gz_acc;
    }

    // 6. Real-space erfc sum
    const e_real = try erfc_real.computeRealSpace(alloc, particles, box_l, alpha, r_cut, fx, fy, fz);

    // 7. Self-energy correction
    var sum_q2: f64 = 0.0;
    for (particles) |p| {
        sum_q2 += p.q * p.q;
    }
    const e_self = -(alpha / @sqrt(std.math.pi)) * sum_q2;

    var net_fx: f64 = 0.0;
    var net_fy: f64 = 0.0;
    var net_fz: f64 = 0.0;
    for (0..particles.len) |i| {
        net_fx += fx[i];
        net_fy += fy[i];
        net_fz += fz[i];
    }

    return PmeResult{
        .e_real = e_real,
        .e_recip = e_recip,
        .e_self = e_self,
        .e_total = e_real + e_recip + e_self,
        .net_fx = net_fx,
        .net_fy = net_fy,
        .net_fz = net_fz,
    };
}
