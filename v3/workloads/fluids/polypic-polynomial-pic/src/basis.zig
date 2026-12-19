const std = @import("std");

pub const F32x4 = @Vector(4, f32);

/// 1D quadratic B-spline stencil + exact orthonormalized 3-mode polynomial basis
/// over the 3 active grid nodes {base, base+1, base+2} (Fu et al. 2017 PolyPIC).
/// Guarantees:
///   sum_{k=0..2} w[k] * phi[a][k] * phi[b][k] == delta_{ab}
/// so 3D tensor products phi_x[a] * phi_y[b] * phi_z[c] form an exact 27-mode
/// orthonormal basis on the 3x3x3 stencil for every fractional particle offset!
pub const Basis1D = struct {
    base: usize,
    w: [3]f32,
    // phi[mode][node] for mode in {0: const, 1: linear, 2: quadratic}, node in {0, 1, 2}
    phi: [3][3]f32,

    pub inline fn compute(coord: f32, max_nodes: usize) Basis1D {
        const clamped = @min(@max(coord, 1.001), @as(f32, @floatFromInt(max_nodes - 2)) - 0.001);
        const b_f = @floor(clamped - 0.5);
        const base: usize = @intFromFloat(b_f);
        const fx = clamped - b_f; // in [0.5, 1.5]

        // Quadratic B-spline weights
        const d0 = 1.5 - fx;
        const d1 = fx - 1.0;
        const d2 = fx - 0.5;
        const w0 = 0.5 * d0 * d0;
        const w1 = 0.75 - d1 * d1;
        const w2 = 0.5 * d2 * d2;

        // Node offsets r_k = (base + k) - coord
        const r0 = -fx;
        const r1 = 1.0 - fx;
        const r2 = 2.0 - fx;

        // Mode 0: constant s0 = 1 (norm^2 = sum w = 1)
        // Mode 1: linear s1 = 2 * r (since sum w * r^2 = 1/4 identically, norm^2 = 1)
        const p1_0 = 2.0 * r0;
        const p1_1 = 2.0 * r1;
        const p1_2 = 2.0 * r2;

        // Mode 2: quadratic q = (r^2 - 0.25), Gram-Schmidt orthogonalized against mode 1
        // (already orthogonal to mode 0 because sum w * (r^2 - 0.25) = 0!)
        const q0 = r0 * r0 - 0.25;
        const q1 = r1 * r1 - 0.25;
        const q2 = r2 * r2 - 0.25;

        const proj1 = w0 * q0 * p1_0 + w1 * q1 * p1_1 + w2 * q2 * p1_2;
        const o0 = q0 - proj1 * p1_0;
        const o1 = q1 - proj1 * p1_1;
        const o2 = q2 - proj1 * p1_2;

        const norm2 = w0 * o0 * o0 + w1 * o1 * o1 + w2 * o2 * o2;
        const inv_norm = if (norm2 > 1e-10) (1.0 / @sqrt(norm2)) else 0.0;

        return Basis1D{
            .base = base,
            .w = .{ w0, w1, w2 },
            .phi = .{
                .{ 1.0, 1.0, 1.0 },
                .{ p1_0, p1_1, p1_2 },
                .{ o0 * inv_norm, o1 * inv_norm, o2 * inv_norm },
            },
        };
    }
};

/// Build the 28-slot (27 active + 1 zero pad) 3D tensor-product polynomial basis vector g[0..28]
/// at stencil node (di, dj, dk) in {0,1,2}^3 using 1D orthonormal bases.
/// Mode ordering: m = (c * 3 + b) * 3 + a  (a=x-deg, b=y-deg, c=z-deg).
pub inline fn evalTensorBasis27(
    bx: *const Basis1D,
    by: *const Basis1D,
    bz: *const Basis1D,
    di: usize,
    dj: usize,
    dk: usize,
) [7]F32x4 {
    const px0 = bx.phi[0][di];
    const px1 = bx.phi[1][di];
    const px2 = bx.phi[2][di];

    const py0 = by.phi[0][dj];
    const py1 = by.phi[1][dj];
    const py2 = by.phi[2][dj];

    const pz0 = bz.phi[0][dk];
    const pz1 = bz.phi[1][dk];
    const pz2 = bz.phi[2][dk];

    // Precompute the 9 xy products
    const xy0 = px0 * py0;
    const xy1 = px1 * py0;
    const xy2 = px2 * py0;
    const xy3 = px0 * py1;
    const xy4 = px1 * py1;
    const xy5 = px2 * py1;
    const xy6 = px0 * py2;
    const xy7 = px1 * py2;
    const xy8 = px2 * py2;

    return .{
        F32x4{ xy0 * pz0, xy1 * pz0, xy2 * pz0, xy3 * pz0 },
        F32x4{ xy4 * pz0, xy5 * pz0, xy6 * pz0, xy7 * pz0 },
        F32x4{ xy8 * pz0, xy0 * pz1, xy1 * pz1, xy2 * pz1 },
        F32x4{ xy3 * pz1, xy4 * pz1, xy5 * pz1, xy6 * pz1 },
        F32x4{ xy7 * pz1, xy8 * pz1, xy0 * pz2, xy1 * pz2 },
        F32x4{ xy2 * pz2, xy3 * pz2, xy4 * pz2, xy5 * pz2 },
        F32x4{ xy6 * pz2, xy7 * pz2, xy8 * pz2, 0.0 },
    };
}

/// Relaxed-SIMD dot product of two 27-mode polynomial vectors (7 x F32x4).
pub inline fn dotModes27(coeffs: *const [7]F32x4, basis: *const [7]F32x4) f32 {
    var acc0: F32x4 = coeffs[0] * basis[0];
    var acc1: F32x4 = coeffs[1] * basis[1];
    acc0 = @mulAdd(F32x4, coeffs[2], basis[2], acc0);
    acc1 = @mulAdd(F32x4, coeffs[3], basis[3], acc1);
    acc0 = @mulAdd(F32x4, coeffs[4], basis[4], acc0);
    acc1 = @mulAdd(F32x4, coeffs[5], basis[5], acc1);
    acc0 = @mulAdd(F32x4, coeffs[6], basis[6], acc0);
    const sum = acc0 + acc1;
    return (sum[0] + sum[1]) + (sum[2] + sum[3]);
}

/// Relaxed-SIMD accumulation: acc[k] += scale * basis[k] for all 27 modes.
pub inline fn accumModes27(acc: *[7]F32x4, basis: *const [7]F32x4, scale: f32) void {
    const vs: F32x4 = @splat(scale);
    inline for (0..7) |k| {
        acc[k] = @mulAdd(F32x4, vs, basis[k], acc[k]);
    }
}

/// Mode-dependent spectral filter (preserves 100% of constant + linear APIC modes,
/// 98% of bilinear/pure-quadratic modes, and 94% of highest cubic+ corner modes).
pub const MODE_DECAY: [7]F32x4 = .{
    // m=0(000), 1(100), 2(200), 3(010)
    F32x4{ 1.00, 1.00, 0.98, 1.00 },
    // m=4(110), 5(210), 6(020), 7(120)
    F32x4{ 0.98, 0.96, 0.98, 0.96 },
    // m=8(220), 9(001), 10(101), 11(201)
    F32x4{ 0.94, 1.00, 0.98, 0.96 },
    // m=12(011), 13(111), 14(211), 15(021)
    F32x4{ 0.98, 0.96, 0.94, 0.96 },
    // m=16(121), 17(221), 18(002), 19(102)
    F32x4{ 0.94, 0.92, 0.98, 0.96 },
    // m=20(202), 21(012), 22(112), 23(212)
    F32x4{ 0.94, 0.96, 0.94, 0.92 },
    // m=24(022), 25(122), 26(222), pad
    F32x4{ 0.94, 0.92, 0.90, 0.00 },
};
