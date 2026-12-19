const std = @import("std");

/// 4D homogeneous control point: [w*x, w*y, w*z, w] stored as SIMD128 f64x2 pairs or f64x4.
/// Using @Vector(4, f64) lets LLVM lower arithmetic directly to Wasm SIMD128 f64x2 pairs.
pub const Vec4 = @Vector(4, f64);
pub const Vec2 = @Vector(2, f64);

pub const MAX_DEGREE: usize = 6;
pub const MAX_ORDER: usize = MAX_DEGREE + 1;

pub const SurfaceEvalResult = struct {
    pos: [3]f64,
    du: [3]f64,
    dv: [3]f64,
    duu: [3]f64,
    duv: [3]f64,
    dvv: [3]f64,
    normal: [3]f64,
    gaussian_k: f64,
    mean_h: f64,
    area_elem: f64,
};

pub const NurbsSurface = struct {
    p: usize, // U degree
    q: usize, // V degree
    nu: usize, // number of control points in U (n + 1)
    nv: usize, // number of control points in V (m + 1)
    knots_u: []const f64, // length nu + p + 1
    knots_v: []const f64, // length nv + q + 1
    ctrl: []const Vec4, // row-major [nu * nv]: (w*x, w*y, w*z, w)

    pub inline fn getCtrl(self: *const NurbsSurface, i: usize, j: usize) Vec4 {
        return self.ctrl[i * self.nv + j];
    }

    pub fn uMin(self: *const NurbsSurface) f64 {
        return self.knots_u[self.p];
    }

    pub fn uMax(self: *const NurbsSurface) f64 {
        return self.knots_u[self.nu];
    }

    pub fn vMin(self: *const NurbsSurface) f64 {
        return self.knots_v[self.q];
    }

    pub fn vMax(self: *const NurbsSurface) f64 {
        return self.knots_v[self.nv];
    }
};

/// Piegl & Tiller Algorithm A2.1: Find knot span index for parameter u.
pub fn findSpan(n_ctrl: usize, degree: usize, u: f64, knots: []const f64) usize {
    const n = n_ctrl - 1;
    if (u >= knots[n + 1]) return n;
    if (u <= knots[degree]) return degree;

    var low: usize = degree;
    var high: usize = n + 1;
    var mid: usize = (low + high) >> 1;
    while (u < knots[mid] or u >= knots[mid + 1]) {
        if (u < knots[mid]) {
            high = mid;
        } else {
            low = mid;
        }
        mid = (low + high) >> 1;
    }
    return mid;
}

/// Piegl & Tiller Algorithm A2.3: Compute nonzero B-spline basis functions and derivatives
/// up to `deriv_order` (<= 2) at parameter `u` in `span`.
/// `ders` has shape [3][MAX_ORDER] where ders[k][j] = N_{span - p + j, p}^{(k)}(u).
pub fn basisFunsDers(
    span: usize,
    u: f64,
    degree: usize,
    deriv_order: usize,
    knots: []const f64,
    ders: *[3][MAX_ORDER]f64,
) void {
    var ndu: [MAX_ORDER][MAX_ORDER]f64 = undefined;
    var left: [MAX_ORDER]f64 = undefined;
    var right: [MAX_ORDER]f64 = undefined;
    var a: [2][MAX_ORDER]f64 = undefined;

    ndu[0][0] = 1.0;
    for (1..degree + 1) |j| {
        left[j] = u - knots[span + 1 - j];
        right[j] = knots[span + j] - u;
        var saved: f64 = 0.0;
        for (0..j) |r| {
            ndu[j][r] = right[r + 1] + left[j - r];
            const temp = ndu[r][j - 1] / ndu[j][r];
            ndu[r][j] = saved + right[r + 1] * temp;
            saved = left[j - r] * temp;
        }
        ndu[j][j] = saved;
    }

    for (0..degree + 1) |j| {
        ders[0][j] = ndu[j][degree];
    }

    for (0..degree + 1) |r| {
        var s1: usize = 0;
        var s2: usize = 1;
        a[0][0] = 1.0;

        for (1..deriv_order + 1) |k| {
            var d: f64 = 0.0;
            const rk: isize = @as(isize, @intCast(r)) - @as(isize, @intCast(k));
            const pk: isize = @as(isize, @intCast(degree)) - @as(isize, @intCast(k));
            const pku: usize = @intCast(pk);

            if (r >= k) {
                a[s2][0] = a[s1][0] / ndu[pku + 1][@intCast(rk)];
                d = a[s2][0] * ndu[@intCast(rk)][pku];
            }

            const j1: usize = if (rk >= -1) 1 else @intCast(-rk);
            const j2: usize = if (@as(isize, @intCast(r)) - 1 <= pk) k - 1 else degree - r;

            if (j1 <= j2) {
                for (j1..j2 + 1) |j| {
                    const idx: usize = @intCast(rk + @as(isize, @intCast(j)));
                    a[s2][j] = (a[s1][j] - a[s1][j - 1]) / ndu[pku + 1][idx];
                    d += a[s2][j] * ndu[idx][pku];
                }
            }

            if (r <= pku) {
                a[s2][k] = -a[s1][k - 1] / ndu[pku + 1][r];
                d += a[s2][k] * ndu[r][pku];
            }

            ders[k][r] = d;
            const tmp = s1;
            s1 = s2;
            s2 = tmp;
        }
    }

    var r_scale: f64 = @floatFromInt(degree);
    for (1..deriv_order + 1) |k| {
        for (0..degree + 1) |j| {
            ders[k][j] *= r_scale;
        }
        if (degree > k) {
            r_scale *= @floatFromInt(degree - k);
        }
    }
}

inline fn dot3(a: [3]f64, b: [3]f64) f64 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

inline fn cross3(a: [3]f64, b: [3]f64) [3]f64 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    };
}

/// Evaluate rational NURBS surface position, 1st/2nd partial derivatives, unit normal,
/// Gaussian curvature K, and Mean curvature H at (u, v).
pub fn evalSurface(surf: *const NurbsSurface, u: f64, v: f64) SurfaceEvalResult {
    const uspan = findSpan(surf.nu, surf.p, u, surf.knots_u);
    const vspan = findSpan(surf.nv, surf.q, v, surf.knots_v);

    const du_ord = @min(@as(usize, 2), surf.p);
    const dv_ord = @min(@as(usize, 2), surf.q);

    var Nu = std.mem.zeroes([3][MAX_ORDER]f64);
    var Nv = std.mem.zeroes([3][MAX_ORDER]f64);

    basisFunsDers(uspan, u, surf.p, du_ord, surf.knots_u, &Nu);
    basisFunsDers(vspan, v, surf.q, dv_ord, surf.knots_v, &Nv);

    // Homogeneous derivative tensor A_{k,l} = sum_{i=0..p} sum_{j=0..q} Nu[k][i] * Nv[l][j] * P_{uspan-p+i, vspan-q+j}
    // Precompute temp[k][l] for k + l <= 2 using SIMD Vec4 accumulation over j first.
    var temp: [3][MAX_ORDER]Vec4 = undefined;
    for (0..du_ord + 1) |k| {
        for (0..surf.q + 1) |l_idx| {
            temp[k][l_idx] = @splat(0.0);
        }
    }

    for (0..surf.q + 1) |l_idx| {
        const j = vspan - surf.q + l_idx;
        var s0: Vec4 = @splat(0.0);
        var s1: Vec4 = @splat(0.0);
        var s2: Vec4 = @splat(0.0);
        for (0..surf.p + 1) |i_idx| {
            const i = uspan - surf.p + i_idx;
            const pt = surf.getCtrl(i, j);
            s0 += pt * @as(Vec4, @splat(Nu[0][i_idx]));
            if (du_ord >= 1) s1 += pt * @as(Vec4, @splat(Nu[1][i_idx]));
            if (du_ord >= 2) s2 += pt * @as(Vec4, @splat(Nu[2][i_idx]));
        }
        temp[0][l_idx] = s0;
        if (du_ord >= 1) temp[1][l_idx] = s1;
        if (du_ord >= 2) temp[2][l_idx] = s2;
    }

    var aders: [3][3]Vec4 = undefined;
    for (0..3) |k| {
        for (0..3) |l| {
            aders[k][l] = @splat(0.0);
        }
    }

    for (0..du_ord + 1) |k| {
        const max_l = @min(2 - k, dv_ord);
        for (0..max_l + 1) |l| {
            var acc: Vec4 = @splat(0.0);
            for (0..surf.q + 1) |s_idx| {
                acc += temp[k][s_idx] * @as(Vec4, @splat(Nv[l][s_idx]));
            }
            aders[k][l] = acc;
        }
    }

    // Rational quotient rule (Piegl & Tiller A4.4) in SIMD Vec4 (only XYZ lanes matter; W handled explicitly)
    const aw = aders[0][0][3];
    const inv_w = 1.0 / aw;
    const w_u = aders[1][0][3];
    const w_v = aders[0][1][3];
    const w_uu = aders[2][0][3];
    const w_uv = aders[1][1][3];
    const w_vv = aders[0][2][3];

    const S00 = aders[0][0] * @as(Vec4, @splat(inv_w));
    const S10 = (aders[1][0] - S00 * @as(Vec4, @splat(w_u))) * @as(Vec4, @splat(inv_w));
    const S01 = (aders[0][1] - S00 * @as(Vec4, @splat(w_v))) * @as(Vec4, @splat(inv_w));

    const S20 = (aders[2][0] - S10 * @as(Vec4, @splat(2.0 * w_u)) - S00 * @as(Vec4, @splat(w_uu))) * @as(Vec4, @splat(inv_w));
    const S11 = (aders[1][1] - S10 * @as(Vec4, @splat(w_v)) - S01 * @as(Vec4, @splat(w_u)) - S00 * @as(Vec4, @splat(w_uv))) * @as(Vec4, @splat(inv_w));
    const S02 = (aders[0][2] - S01 * @as(Vec4, @splat(2.0 * w_v)) - S00 * @as(Vec4, @splat(w_vv))) * @as(Vec4, @splat(inv_w));

    const pos = [3]f64{ S00[0], S00[1], S00[2] };
    const du = [3]f64{ S10[0], S10[1], S10[2] };
    const dv = [3]f64{ S01[0], S01[1], S01[2] };
    const duu = [3]f64{ S20[0], S20[1], S20[2] };
    const duv = [3]f64{ S11[0], S11[1], S11[2] };
    const dvv = [3]f64{ S02[0], S02[1], S02[2] };

    // Differential geometry: First & Second Fundamental Forms
    const E = dot3(du, du);
    const F = dot3(du, dv);
    const G = dot3(dv, dv);

    const n_raw = cross3(du, dv);
    const n_len_sq = dot3(n_raw, n_raw);
    const area_elem = @sqrt(n_len_sq);
    var normal = [3]f64{ 0.0, 0.0, 1.0 };
    var k_gauss: f64 = 0.0;
    var h_mean: f64 = 0.0;

    if (area_elem > 1e-12) {
        const inv_len = 1.0 / area_elem;
        normal = .{ n_raw[0] * inv_len, n_raw[1] * inv_len, n_raw[2] * inv_len };
        const L = dot3(duu, normal);
        const M = dot3(duv, normal);
        const N = dot3(dvv, normal);
        const denom = E * G - F * F;
        if (@abs(denom) > 1e-14) {
            k_gauss = (L * N - M * M) / denom;
            h_mean = (E * N - 2.0 * F * M + G * L) / (2.0 * denom);
        }
    }

    return .{
        .pos = pos,
        .du = du,
        .dv = dv,
        .duu = duu,
        .duv = duv,
        .dvv = dvv,
        .normal = normal,
        .gaussian_k = k_gauss,
        .mean_h = h_mean,
        .area_elem = area_elem,
    };
}
