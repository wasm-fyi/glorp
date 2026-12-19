const std = @import("std");

/// Centered quadratic B-spline basis B_2(t) supported on [-1.5, 1.5].
pub inline fn evalB2(t: f32) f32 {
    const a = @abs(t);
    if (a < 0.5) {
        return 0.75 - a * a;
    } else if (a < 1.5) {
        const d = 1.5 - a;
        return 0.5 * d * d;
    }
    return 0.0;
}

/// First derivative B_2'(t) of the centered quadratic B-spline.
pub inline fn evalB2Deriv(t: f32) f32 {
    if (t >= -0.5 and t <= 0.5) {
        return -2.0 * t;
    } else if (t > 0.5 and t < 1.5) {
        return -(1.5 - t);
    } else if (t > -1.5 and t < -0.5) {
        return t + 1.5;
    }
    return 0.0;
}

/// Exact analytically integrated 1D quadratic B-spline Galerkin inner products for
/// neighbor offsets delta in {-1, 0, +1} (indexed by delta + 1 in [0..2]):
///
///   MASS_1D[d+1]  = integral_{-inf}^{inf} B_2(t)  * B_2(t - d)  dt
///   STIFF_1D[d+1] = integral_{-inf}^{inf} B_2'(t) * B_2'(t - d) dt
///   DIV_1D[d+1]   = integral_{-inf}^{inf} B_2'(t) * B_2(t - d)  dt
///
/// Exact rational values for centered quadratic B-spline B_2:
///   <B_2, B_2>(0)   = 11/20 = 0.55,    <B_2, B_2>(±1)   = 13/60 ≈ 0.2166667
///   <B_2', B_2'>(0) = 1.0,             <B_2', B_2'>(±1) = -1/3  ≈ -0.3333333
///   <B_2', B_2>(0)  = 0.0,             <B_2', B_2>(+1)  = -5/12, <B_2', B_2>(-1) = +5/12
pub const MASS_1D: [3]f32 = .{ 13.0 / 60.0, 11.0 / 20.0, 13.0 / 60.0 };
pub const STIFF_1D: [3]f32 = .{ -1.0 / 3.0, 1.0, -1.0 / 3.0 };
pub const DIV_1D: [3]f32 = .{ 5.0 / 12.0, 0.0, -5.0 / 12.0 };

/// Precomputed 3D tensor-product 27-point B-spline Galerkin stencils.
/// Indexed by `n_idx = (dz + 1) * 9 + (dy + 1) * 3 + (dx + 1)` in [0..26].
/// Positive-definite Laplacian operator A = -Delta:
///   A[o, o'] = <grad F_o, grad F_{o'}> = S_x M_y M_z + M_x S_y M_z + M_x M_y S_z
pub const LAPLACIAN_27: [27]f32 = blk: {
    @setEvalBranchQuota(4000);
    var table: [27]f32 = undefined;
    var dz: usize = 0;
    while (dz < 3) : (dz += 1) {
        var dy: usize = 0;
        while (dy < 3) : (dy += 1) {
            var dx: usize = 0;
            while (dx < 3) : (dx += 1) {
                const idx = dz * 9 + dy * 3 + dx;
                table[idx] =
                    STIFF_1D[dx] * MASS_1D[dy] * MASS_1D[dz] +
                    MASS_1D[dx] * STIFF_1D[dy] * MASS_1D[dz] +
                    MASS_1D[dx] * MASS_1D[dy] * STIFF_1D[dz];
            }
        }
    }
    break :blk table;
};

/// Precomputed 3D B-spline mass stencil <F_o, F_{o'}> = M_x M_y M_z.
pub const MASS_27: [27]f32 = blk: {
    @setEvalBranchQuota(4000);
    var table: [27]f32 = undefined;
    var dz: usize = 0;
    while (dz < 3) : (dz += 1) {
        var dy: usize = 0;
        while (dy < 3) : (dy += 1) {
            var dx: usize = 0;
            while (dx < 3) : (dx += 1) {
                const idx = dz * 9 + dy * 3 + dx;
                table[idx] = MASS_1D[dx] * MASS_1D[dy] * MASS_1D[dz];
            }
        }
    }
    break :blk table;
};

/// Precomputed 3D B-spline divergence stencils:
///   DIV_27[axis][idx] = <dF_o/dx_axis, F_{o'}>
/// Using integration by parts:
///   <-Delta chi, F_o> = <grad chi, grad F_o> = <V, grad F_o>
///   so RHS b_o = sum_{o'} V_{o'} . <grad F_o, F_{o'}>
pub const DIV_27: [3][27]f32 = blk: {
    @setEvalBranchQuota(6000);
    var table: [3][27]f32 = undefined;
    var dz: usize = 0;
    while (dz < 3) : (dz += 1) {
        var dy: usize = 0;
        while (dy < 3) : (dy += 1) {
            var dx: usize = 0;
            while (dx < 3) : (dx += 1) {
                const idx = dz * 9 + dy * 3 + dx;
                table[0][idx] = DIV_1D[dx] * MASS_1D[dy] * MASS_1D[dz];
                table[1][idx] = MASS_1D[dx] * DIV_1D[dy] * MASS_1D[dz];
                table[2][idx] = MASS_1D[dx] * MASS_1D[dy] * DIV_1D[dz];
            }
        }
    }
    break :blk table;
};

/// 3D tensor-product quadratic B-spline value for offset (dx, dy, dz) in cell units.
pub inline fn eval3D(dx: f32, dy: f32, dz: f32) f32 {
    return evalB2(dx) * evalB2(dy) * evalB2(dz);
}
