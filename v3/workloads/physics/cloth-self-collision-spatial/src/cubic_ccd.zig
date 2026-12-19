const std = @import("std");
const v3 = @import("vec3.zig");
const Vec3 = v3.Vec3;

/// Evaluates cubic polynomial f(t) = ((a*t + b)*t + c)*t + d via Horner's rule.
inline fn evalCubic(a: f64, b: f64, c: f64, d: f64, t: f64) f64 {
    return ((a * t + b) * t + c) * t + d;
}

inline fn evalCubicDeriv(a: f64, b: f64, c: f64, t: f64) f64 {
    return (3.0 * a * t + 2.0 * b) * t + c;
}

/// Safeguarded Newton-Bisection root finder on a monotone bracket [lo, hi] where
/// f(lo) and f(hi) have opposite signs (or near zero).
fn refineRootInBracket(a: f64, b: f64, c: f64, d: f64, lo_in: f64, hi_in: f64) f64 {
    var lo = lo_in;
    var hi = hi_in;
    var flo = evalCubic(a, b, c, d, lo);
    const fhi = evalCubic(a, b, c, d, hi);

    if (@abs(flo) < 1.0e-14) return lo;
    if (@abs(fhi) < 1.0e-14) return hi;

    var t = 0.5 * (lo + hi);
    var iter: u32 = 0;
    while (iter < 32) : (iter += 1) {
        const ft = evalCubic(a, b, c, d, t);
        if (@abs(ft) < 1.0e-13 or (hi - lo) < 1.0e-12) {
            return t;
        }
        if ((flo > 0.0 and ft > 0.0) or (flo < 0.0 and ft < 0.0)) {
            lo = t;
            flo = ft;
        } else {
            hi = t;
        }

        const df = evalCubicDeriv(a, b, c, t);
        const mid = 0.5 * (lo + hi);
        if (@abs(df) > 1.0e-14) {
            const nt = t - ft / df;
            if (nt > lo and nt < hi) {
                t = nt;
            } else {
                t = mid;
            }
        } else {
            t = mid;
        }
    }
    return 0.5 * (lo + hi);
}

/// Finds all real roots in [0, 1] of a*t^3 + b*t^2 + c*t + d = 0 in ascending order.
/// Uses derivative critical points to partition [0, 1] into strictly monotone intervals,
/// guaranteeing zero missed roots even for grazing/double roots.
pub fn solveCubicInUnitInterval(a: f64, b: f64, c: f64, d: f64, roots_out: *[3]f64) usize {
    var count: usize = 0;
    const scale = @max(@max(@abs(a), @abs(b)), @max(@abs(c), @abs(d)));
    if (scale < 1.0e-15) {
        // Coplanar throughout entire step -> report t = 0
        roots_out[0] = 0.0;
        return 1;
    }

    const na = a / scale;
    const nb = b / scale;
    const nc = c / scale;
    const nd = d / scale;

    // Degenerate cubic -> quadratic / linear
    if (@abs(na) < 1.0e-11) {
        if (@abs(nb) < 1.0e-11) {
            if (@abs(nc) >= 1.0e-11) {
                const t = -nd / nc;
                if (t >= -1.0e-9 and t <= 1.0 + 1.0e-9) {
                    roots_out[0] = std.math.clamp(t, 0.0, 1.0);
                    return 1;
                }
            }
            return 0;
        }
        const disc = nc * nc - 4.0 * nb * nd;
        if (disc < -1.0e-12) return 0;
        const sq = if (disc > 0.0) @sqrt(disc) else 0.0;
        var r0 = (-nc - sq) / (2.0 * nb);
        var r1 = (-nc + sq) / (2.0 * nb);
        if (r0 > r1) {
            const tmp = r0;
            r0 = r1;
            r1 = tmp;
        }
        if (r0 >= -1.0e-9 and r0 <= 1.0 + 1.0e-9) {
            roots_out[count] = std.math.clamp(r0, 0.0, 1.0);
            count += 1;
        }
        if (r1 >= -1.0e-9 and r1 <= 1.0 + 1.0e-9 and (count == 0 or @abs(r1 - roots_out[count - 1]) > 1.0e-8)) {
            roots_out[count] = std.math.clamp(r1, 0.0, 1.0);
            count += 1;
        }
        return count;
    }

    // Collect partition points: 0.0, any critical points of f'(t) in (0, 1), and 1.0
    var pts: [4]f64 = undefined;
    var npts: usize = 0;
    pts[npts] = 0.0;
    npts += 1;

    // Critical points from 3*na*t^2 + 2*nb*t + nc = 0
    const qa = 3.0 * na;
    const qb = 2.0 * nb;
    const disc = qb * qb - 4.0 * qa * nc;
    if (disc >= 0.0) {
        const sq = @sqrt(disc);
        var c0 = (-qb - sq) / (2.0 * qa);
        var c1 = (-qb + sq) / (2.0 * qa);
        if (c0 > c1) {
            const tmp = c0;
            c0 = c1;
            c1 = tmp;
        }
        if (c0 > 1.0e-9 and c0 < 1.0 - 1.0e-9) {
            pts[npts] = c0;
            npts += 1;
        }
        if (c1 > 1.0e-9 and c1 < 1.0 - 1.0e-9 and (npts == 1 or @abs(c1 - pts[npts - 1]) > 1.0e-9)) {
            pts[npts] = c1;
            npts += 1;
        }
    }
    pts[npts] = 1.0;
    npts += 1;

    // Scan each strictly monotone interval [pts[i], pts[i+1]]
    var i: usize = 0;
    while (i + 1 < npts) : (i += 1) {
        const t0 = pts[i];
        const t1 = pts[i + 1];
        const f0 = evalCubic(na, nb, nc, nd, t0);
        const f1 = evalCubic(na, nb, nc, nd, t1);

        if (@abs(f0) <= 1.0e-11) {
            if (count == 0 or @abs(t0 - roots_out[count - 1]) > 1.0e-7) {
                roots_out[count] = t0;
                count += 1;
            }
        } else if ((f0 < 0.0 and f1 > 0.0) or (f0 > 0.0 and f1 < 0.0)) {
            const r = refineRootInBracket(na, nb, nc, nd, t0, t1);
            if (count == 0 or @abs(r - roots_out[count - 1]) > 1.0e-7) {
                roots_out[count] = r;
                count += 1;
            }
        } else if (i + 2 == npts and @abs(f1) <= 1.0e-11) {
            if (count == 0 or @abs(t1 - roots_out[count - 1]) > 1.0e-7) {
                roots_out[count] = t1;
                count += 1;
            }
        }
    }

    return count;
}

/// Builds cubic coefficients of det(A0 + t*Av, B0 + t*Bv, C0 + t*Cv) = a*t^3 + b*t^2 + c*t + d.
inline fn coplanarityCubicCoeffs(
    a0: Vec3,
    av: Vec3,
    b0: Vec3,
    bv: Vec3,
    c0: Vec3,
    cv: Vec3,
) struct { a: f64, b: f64, c: f64, d: f64 } {
    const ab_00 = a0.cross(b0);
    const ab_10 = av.cross(b0);
    const ab_01 = a0.cross(bv);
    const ab_11 = av.cross(bv);

    const k0 = ab_00;
    const k1 = ab_10.add(ab_01);
    const k2 = ab_11;

    return .{
        .d = k0.dot(c0),
        .c = k0.dot(cv) + k1.dot(c0),
        .b = k1.dot(cv) + k2.dot(c0),
        .a = k2.dot(cv),
    };
}

pub const VfContact = struct {
    toi: f64,
    w1: f64,
    w2: f64,
    w3: f64,
    normal: Vec3,
    dist: f64,
};

/// Provot / Bridson Continuous Vertex-Face Collision Detection over t in [0, 1].
/// Vertex `x0` moves by displacement `d0 = v0 * dt` against triangle `(x1, x2, x3)` moving by `(d1, d2, d3)`.
pub fn ccdVertexFace(
    x0: Vec3,
    d0: Vec3,
    x1: Vec3,
    d1: Vec3,
    x2: Vec3,
    d2: Vec3,
    x3: Vec3,
    d3: Vec3,
    thickness: f64,
) ?VfContact {
    const coeffs = coplanarityCubicCoeffs(
        x1.sub(x0),
        d1.sub(d0),
        x2.sub(x0),
        d2.sub(d0),
        x3.sub(x0),
        d3.sub(d0),
    );

    var roots: [3]f64 = undefined;
    const nroots = solveCubicInUnitInterval(coeffs.a, coeffs.b, coeffs.c, coeffs.d, &roots);
    const thick_sq = thickness * thickness;

    var i: usize = 0;
    while (i < nroots) : (i += 1) {
        const t = roots[i];
        const p0 = x0.add(d0.scale(t));
        const p1 = x1.add(d1.scale(t));
        const p2 = x2.add(d2.scale(t));
        const p3 = x3.add(d3.scale(t));

        const res = v3.pointTriangleClosest(p0, p1, p2, p3);
        if (res.dist_sq <= thick_sq) {
            // Compute geometric triangle normal oriented toward initial vertex side
            var n = p2.sub(p1).cross(p3.sub(p1)).normalized();
            const init_tri_pt = x1.scale(res.w0).add(x2.scale(res.w1)).add(x3.scale(res.w2));
            if (x0.sub(init_tri_pt).dot(n) < 0.0) {
                n = n.scale(-1.0);
            }
            const rel_d = d0.sub(d1.scale(res.w0).add(d2.scale(res.w1)).add(d3.scale(res.w2)));
            if (rel_d.dot(n) < -1.0e-9) {
                return .{
                    .toi = t,
                    .w1 = res.w0,
                    .w2 = res.w1,
                    .w3 = res.w2,
                    .normal = n,
                    .dist = @sqrt(res.dist_sq),
                };
            }
        }
    }
    return null;
}

pub const EeContact = struct {
    toi: f64,
    s: f64,
    t: f64,
    normal: Vec3,
    dist: f64,
};

/// Provot / Bridson Continuous Edge-Edge Collision Detection over t in [0, 1].
/// Edge `(x0, x1)` moving by `(d0, d1)` vs Edge `(x2, x3)` moving by `(d2, d3)`.
pub fn ccdEdgeEdge(
    x0: Vec3,
    d0: Vec3,
    x1: Vec3,
    d1: Vec3,
    x2: Vec3,
    d2: Vec3,
    x3: Vec3,
    d3: Vec3,
    thickness: f64,
) ?EeContact {
    const coeffs = coplanarityCubicCoeffs(
        x1.sub(x0),
        d1.sub(d0),
        x3.sub(x2),
        d3.sub(d2),
        x2.sub(x0),
        d2.sub(d0),
    );

    var roots: [3]f64 = undefined;
    const nroots = solveCubicInUnitInterval(coeffs.a, coeffs.b, coeffs.c, coeffs.d, &roots);
    const thick_sq = thickness * thickness;

    var i: usize = 0;
    while (i < nroots) : (i += 1) {
        const toi = roots[i];
        const p0 = x0.add(d0.scale(toi));
        const p1 = x1.add(d1.scale(toi));
        const p2 = x2.add(d2.scale(toi));
        const p3 = x3.add(d3.scale(toi));

        const res = v3.segmentSegmentClosest(p0, p1, p2, p3);
        if (res.dist_sq <= thick_sq) {
            // Reject near-parallel degenerate edge grazes
            const e1 = p1.sub(p0);
            const e2 = p3.sub(p2);
            const cr = e1.cross(e2);
            if (cr.normSq() < 1.0e-12 * e1.normSq() * e2.normSq()) {
                continue;
            }
            var n = cr.normalized();
            const init_c0 = x0.scale(1.0 - res.s).add(x1.scale(res.s));
            const init_c1 = x2.scale(1.0 - res.t).add(x3.scale(res.t));
            if (init_c0.sub(init_c1).dot(n) < 0.0) {
                n = n.scale(-1.0);
            }
            const rel_d = d0.scale(1.0 - res.s).add(d1.scale(res.s))
                .sub(d2.scale(1.0 - res.t).add(d3.scale(res.t)));
            if (rel_d.dot(n) < -1.0e-9) {
                return .{
                    .toi = toi,
                    .s = res.s,
                    .t = res.t,
                    .normal = n,
                    .dist = @sqrt(res.dist_sq),
                };
            }
        }
    }
    return null;
}
