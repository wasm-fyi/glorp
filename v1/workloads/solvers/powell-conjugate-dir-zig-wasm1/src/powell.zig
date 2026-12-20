const std = @import("std");
const brent = @import("brent.zig");

pub const PowellStats = struct {
    f_min: f64,
    iters: u32,
    evals: u32,
    dir_updates: u32,
    x: [brent.MAX_DIM]f64,
};

pub fn minimizePowell(
    dim: usize,
    x0: []const f64,
    f: brent.EvalFn,
    max_iters: u32,
    ftol: f64,
) PowellStats {
    var x: [brent.MAX_DIM]f64 = @splat(0.0);
    var x_start: [brent.MAX_DIM]f64 = @splat(0.0);
    var x_ext: [brent.MAX_DIM]f64 = @splat(0.0);
    var d_new: [brent.MAX_DIM]f64 = @splat(0.0);

    for (0..dim) |i| {
        x[i] = x0[i];
    }

    // Orthonormal coordinate basis
    var dirs: [brent.MAX_DIM][brent.MAX_DIM]f64 = undefined;
    for (0..dim) |i| {
        dirs[i] = @splat(0.0);
        dirs[i][i] = 1.0;
    }

    var fx = f(x[0..dim]);
    var total_evals: u32 = 1;
    var dir_updates: u32 = 0;
    var iters: u32 = 0;

    while (iters < max_iters) : (iters += 1) {
        const fp = fx;
        x_start = x;

        var ibig: usize = 0;
        var del: f64 = 0.0;

        for (0..dim) |i| {
            const fptt = fx;
            const lr = brent.brentLineMinimize(dim, &x, &dirs[i], fx, f, 1e-6);
            total_evals += lr.evals;
            if (lr.f_min < fx) {
                var next_x: [brent.MAX_DIM]f64 = @splat(0.0);
                brent.simdAddScaled(&next_x, &x, &dirs[i], lr.alpha);
                x = next_x;
                fx = lr.f_min;
            }
            const drop = fptt - fx;
            if (drop > del) {
                del = drop;
                ibig = i;
            }
        }

        if (2.0 * (fp - fx) <= ftol * (@abs(fp) + @abs(fx)) + 1e-14) {
            break;
        }

        // Extrapolated point x_ext = 2*x - x_start and new conjugate direction d_new = x - x_start
        comptime var k: usize = 0;
        inline while (k < brent.MAX_DIM) : (k += 4) {
            const vx: @Vector(4, f64) = x[k..][0..4].*;
            const vxs: @Vector(4, f64) = x_start[k..][0..4].*;
            x_ext[k..][0..4].* = @as(@Vector(4, f64), @splat(2.0)) * vx - vxs;
            d_new[k..][0..4].* = vx - vxs;
        }

        const f_ext = f(x_ext[0..dim]);
        total_evals += 1;

        if (f_ext < fp) {
            const diff1 = fp - fx - del;
            const diff2 = fp - f_ext;
            const lhs = 2.0 * (fp - 2.0 * fx + f_ext) * diff1 * diff1;
            const rhs = del * diff2 * diff2;
            if (lhs < rhs) {
                const n2 = brent.simdNormSq(&d_new, dim);
                if (n2 > 1e-20) {
                    const inv_norm = 1.0 / @sqrt(n2);
                    comptime var j: usize = 0;
                    inline while (j < brent.MAX_DIM) : (j += 4) {
                        const vd: @Vector(4, f64) = d_new[j..][0..4].*;
                        d_new[j..][0..4].* = vd * @as(@Vector(4, f64), @splat(inv_norm));
                    }
                    const lr = brent.brentLineMinimize(dim, &x, &d_new, fx, f, 1e-6);
                    total_evals += lr.evals;
                    if (lr.f_min < fx) {
                        var next_x: [brent.MAX_DIM]f64 = @splat(0.0);
                        brent.simdAddScaled(&next_x, &x, &d_new, lr.alpha);
                        x = next_x;
                        fx = lr.f_min;
                    }
                    dirs[ibig] = dirs[dim - 1];
                    dirs[dim - 1] = d_new;
                    dir_updates += 1;
                }
            }
        }
    }

    return .{
        .f_min = fx,
        .iters = iters,
        .evals = total_evals,
        .dir_updates = dir_updates,
        .x = x,
    };
}
