const std = @import("std");
const math = std.math;

pub const Vec2 = struct {
    x: f64,
    y: f64,

    pub inline fn add(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }

    pub inline fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }

    pub inline fn scale(a: Vec2, s: f64) Vec2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }

    pub inline fn dot(a: Vec2, b: Vec2) f64 {
        return a.x * b.x + a.y * b.y;
    }

    pub inline fn cross(a: Vec2, b: Vec2) f64 {
        return a.x * b.y - a.y * b.x;
    }

    pub inline fn distSq(a: Vec2, b: Vec2) f64 {
        const dx = a.x - b.x;
        const dy = a.y - b.y;
        return dx * dx + dy * dy;
    }

    pub inline fn dist(a: Vec2, b: Vec2) f64 {
        return @sqrt(distSq(a, b));
    }

    pub inline fn mid(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = 0.5 * (a.x + b.x), .y = 0.5 * (a.y + b.y) };
    }
};

pub const Circumcircle = struct {
    center: Vec2,
    radius_sq: f64,
    radius: f64,
};

// Shewchuk adaptive floating-point expansion constants (IEEE-754 binary64)
const EPSILON: f64 = 0x1.0p-53;
const SPLITTER: f64 = 134217729.0; // 2^27 + 1
const CCWERRBOUND_A: f64 = (3.0 + 16.0 * EPSILON) * EPSILON;
const CCWERRBOUND_B: f64 = (2.0 + 12.0 * EPSILON) * EPSILON;
const CCWERRBOUND_C: f64 = (9.0 + 64.0 * EPSILON) * EPSILON * EPSILON;
const RESULTERRBOUND: f64 = (3.0 + 8.0 * EPSILON) * EPSILON;
const ICCERRBOUND_A: f64 = (10.0 + 96.0 * EPSILON) * EPSILON;

const TwoVal = struct {
    hi: f64,
    lo: f64,
};

inline fn fastTwoSum(a: f64, b: f64) TwoVal {
    const x = a + b;
    const bv = x - a;
    return .{ .hi = x, .lo = b - bv };
}

inline fn twoSum(a: f64, b: f64) TwoVal {
    const x = a + b;
    const bv = x - a;
    const av = x - bv;
    const br = b - bv;
    const ar = a - av;
    return .{ .hi = x, .lo = ar + br };
}

inline fn twoDiff(a: f64, b: f64) TwoVal {
    const x = a - b;
    const bv = a - x;
    const av = x + bv;
    const br = bv - b;
    const ar = a - av;
    return .{ .hi = x, .lo = ar + br };
}

inline fn split(a: f64) TwoVal {
    const c = SPLITTER * a;
    const abig = c - a;
    const ahi = c - abig;
    const alo = a - ahi;
    return .{ .hi = ahi, .lo = alo };
}

inline fn twoProduct(a: f64, b: f64) TwoVal {
    const x = a * b;
    const sa = split(a);
    const sb = split(b);
    const err1 = x - (sa.hi * sb.hi);
    const err2 = err1 - (sa.lo * sb.hi);
    const err3 = err2 - (sa.hi * sb.lo);
    return .{ .hi = x, .lo = (sa.lo * sb.lo) - err3 };
}

inline fn twoOneProduct(a1: f64, a0: f64, b: f64) [4]f64 {
    const sb = split(b);
    const p0 = twoProductPresplit(a0, b, sb);
    const p1 = twoProductPresplit(a1, b, sb);
    const s1 = twoSum(p0.hi, p1.lo);
    const s2 = fastTwoSum(p1.hi, s1.hi);
    return .{ p0.lo, s1.lo, s2.lo, s2.hi };
}

inline fn twoProductPresplit(a: f64, b: f64, sb: TwoVal) TwoVal {
    const x = a * b;
    const sa = split(a);
    const err1 = x - (sa.hi * sb.hi);
    const err2 = err1 - (sa.lo * sb.hi);
    const err3 = err2 - (sa.hi * sb.lo);
    return .{ .hi = x, .lo = (sa.lo * sb.lo) - err3 };
}

fn twoTwoDiff(a1: f64, a0: f64, b1: f64, b0: f64) [4]f64 {
    const j = twoDiff(a0, b0);
    const i = twoSum(a1, j.hi);
    const k = twoDiff(i.hi, b1);
    const l = twoSum(i.lo, j.lo);
    const m = twoSum(k.lo, l.hi);
    const n = fastTwoSum(k.hi, m.hi);
    return .{ l.lo, m.lo, n.lo, n.hi };
}

fn fastExpansionSumZeroElim(e: []const f64, f: []const f64, h: []f64) usize {
    var q: f64 = undefined;
    var qnew: f64 = undefined;
    var enow = e[0];
    var fnow = f[0];
    var eindex: usize = 0;
    var findex: usize = 0;

    if ((fnow > enow) == (fnow > -enow)) {
        q = enow;
        eindex += 1;
        if (eindex < e.len) enow = e[eindex];
    } else {
        q = fnow;
        findex += 1;
        if (findex < f.len) fnow = f[findex];
    }

    var hindex: usize = 0;
    if (eindex < e.len and findex < f.len) {
        if ((fnow > enow) == (fnow > -enow)) {
            const s = fastTwoSum(enow, q);
            qnew = s.hi;
            if (s.lo != 0.0) {
                h[hindex] = s.lo;
                hindex += 1;
            }
            eindex += 1;
            if (eindex < e.len) enow = e[eindex];
        } else {
            const s = fastTwoSum(fnow, q);
            qnew = s.hi;
            if (s.lo != 0.0) {
                h[hindex] = s.lo;
                hindex += 1;
            }
            findex += 1;
            if (findex < f.len) fnow = f[findex];
        }
        q = qnew;
        while (eindex < e.len and findex < f.len) {
            if ((fnow > enow) == (fnow > -enow)) {
                const s = twoSum(q, enow);
                q = s.hi;
                if (s.lo != 0.0) {
                    h[hindex] = s.lo;
                    hindex += 1;
                }
                eindex += 1;
                if (eindex < e.len) enow = e[eindex];
            } else {
                const s = twoSum(q, fnow);
                q = s.hi;
                if (s.lo != 0.0) {
                    h[hindex] = s.lo;
                    hindex += 1;
                }
                findex += 1;
                if (findex < f.len) fnow = f[findex];
            }
        }
    }

    while (eindex < e.len) {
        const s = twoSum(q, enow);
        q = s.hi;
        if (s.lo != 0.0) {
            h[hindex] = s.lo;
            hindex += 1;
        }
        eindex += 1;
        if (eindex < e.len) enow = e[eindex];
    }

    while (findex < f.len) {
        const s = twoSum(q, fnow);
        q = s.hi;
        if (s.lo != 0.0) {
            h[hindex] = s.lo;
            hindex += 1;
        }
        findex += 1;
        if (findex < f.len) fnow = f[findex];
    }

    if (q != 0.0 or hindex == 0) {
        h[hindex] = q;
        hindex += 1;
    }
    return hindex;
}

fn scaleExpansionZeroElim(e: []const f64, b: f64, h: []f64) usize {
    const sb = split(b);
    var p = twoProductPresplit(e[0], b, sb);
    var q = p.hi;
    var hindex: usize = 0;
    if (p.lo != 0.0) {
        h[hindex] = p.lo;
        hindex += 1;
    }
    for (e[1..]) |enow| {
        p = twoProductPresplit(enow, b, sb);
        const s1 = twoSum(q, p.lo);
        if (s1.lo != 0.0) {
            h[hindex] = s1.lo;
            hindex += 1;
        }
        const s2 = fastTwoSum(p.hi, s1.hi);
        q = s2.hi;
        if (s2.lo != 0.0) {
            h[hindex] = s2.lo;
            hindex += 1;
        }
    }
    if (q != 0.0 or hindex == 0) {
        h[hindex] = q;
        hindex += 1;
    }
    return hindex;
}

fn estimate(e: []const f64) f64 {
    var q = e[0];
    for (e[1..]) |v| {
        q += v;
    }
    return q;
}

fn orient2dAdapt(pa: Vec2, pb: Vec2, pc: Vec2, detsum: f64) f64 {
    const acx = pa.x - pc.x;
    const bcx = pb.x - pc.x;
    const acy = pa.y - pc.y;
    const bcy = pb.y - pc.y;

    const detleft = twoProduct(acx, bcy);
    const detright = twoProduct(acy, bcx);
    const b_arr = twoTwoDiff(detleft.hi, detleft.lo, detright.hi, detright.lo);

    var det = estimate(&b_arr);
    var errbound = CCWERRBOUND_B * detsum;
    if (det >= errbound or -det >= errbound) return det;

    const acxtail = twoDiff(pa.x, pc.x).lo;
    const bcxtail = twoDiff(pb.x, pc.x).lo;
    const acytail = twoDiff(pa.y, pc.y).lo;
    const bcytail = twoDiff(pb.y, pc.y).lo;

    if (acxtail == 0.0 and acytail == 0.0 and bcxtail == 0.0 and bcytail == 0.0) {
        return det;
    }

    errbound = CCWERRBOUND_C * detsum + RESULTERRBOUND * @abs(det);
    det += (acx * bcytail + bcy * acxtail) - (acy * bcxtail + bcx * acytail);
    if (det >= errbound or -det >= errbound) return det;

    var c1: [8]f64 = undefined;
    var c2: [12]f64 = undefined;
    var d: [16]f64 = undefined;

    const s1 = twoProduct(acxtail, bcy);
    const s2 = twoProduct(acytail, bcx);
    const u = twoTwoDiff(s1.hi, s1.lo, s2.hi, s2.lo);
    const c1len = fastExpansionSumZeroElim(&b_arr, &u, &c1);

    const s3 = twoProduct(acx, bcytail);
    const s4 = twoProduct(acy, bcxtail);
    const v = twoTwoDiff(s3.hi, s3.lo, s4.hi, s4.lo);
    const c2len = fastExpansionSumZeroElim(c1[0..c1len], &v, &c2);

    const s5 = twoProduct(acxtail, bcytail);
    const s6 = twoProduct(acytail, bcxtail);
    const w = twoTwoDiff(s5.hi, s5.lo, s6.hi, s6.lo);
    const dlen = fastExpansionSumZeroElim(c2[0..c2len], &w, &d);

    return d[dlen - 1];
}

/// Exact adaptive 2D orientation predicate.
/// Returns > 0 if (a, b, c) is counter-clockwise, < 0 if clockwise, 0 if collinear.
pub fn orient2d(a: Vec2, b: Vec2, c: Vec2) f64 {
    const detleft = (a.x - c.x) * (b.y - c.y);
    const detright = (a.y - c.y) * (b.x - c.x);
    const det = detleft - detright;

    var detsum: f64 = undefined;
    if (detleft > 0.0) {
        if (detright <= 0.0) return det;
        detsum = detleft + detright;
    } else if (detleft < 0.0) {
        if (detright >= 0.0) return det;
        detsum = -detleft - detright;
    } else {
        return det;
    }

    const errbound = CCWERRBOUND_A * detsum;
    if (det >= errbound or -det >= errbound) return det;

    return orient2dAdapt(a, b, c, detsum);
}

fn negExpansion(e: []f64) void {
    for (e) |*v| v.* = -v.*;
}

fn mult2x2Diff(a: f64, b: f64, c: f64, d: f64) [4]f64 {
    const p1 = twoProduct(a, b);
    const p2 = twoProduct(c, d);
    return twoTwoDiff(p1.hi, p1.lo, p2.hi, p2.lo);
}

fn incircleExact(pa: Vec2, pb: Vec2, pc: Vec2, pd: Vec2) f64 {
    const axby = twoProduct(pa.x, pb.y);
    const bxay = twoProduct(pb.x, pa.y);
    const ab = twoTwoDiff(axby.hi, axby.lo, bxay.hi, bxay.lo);

    const bxcy = twoProduct(pb.x, pc.y);
    const cxby = twoProduct(pc.x, pb.y);
    const bc = twoTwoDiff(bxcy.hi, bxcy.lo, cxby.hi, cxby.lo);

    const cxdy = twoProduct(pc.x, pd.y);
    const dxcy = twoProduct(pd.x, pc.y);
    const cd = twoTwoDiff(cxdy.hi, cxdy.lo, dxcy.hi, dxcy.lo);

    const dxay = twoProduct(pd.x, pa.y);
    const axdy = twoProduct(pa.x, pd.y);
    const da = twoTwoDiff(dxay.hi, dxay.lo, axdy.hi, axdy.lo);

    const axcy = twoProduct(pa.x, pc.y);
    const cxay = twoProduct(pc.x, pa.y);
    const ac = twoTwoDiff(axcy.hi, axcy.lo, cxay.hi, cxay.lo);

    const bxdy = twoProduct(pb.x, pd.y);
    const dxby = twoProduct(pd.x, pb.y);
    const bd = twoTwoDiff(bxdy.hi, bxdy.lo, dxby.hi, dxby.lo);

    var temp8a: [8]f64 = undefined;
    var temp8b: [8]f64 = undefined;
    var abc: [24]f64 = undefined;
    var bcd: [24]f64 = undefined;
    var cda: [24]f64 = undefined;
    var dab: [24]f64 = undefined;

    const temp8alen = fastExpansionSumZeroElim(&cd, &da, &temp8a);
    var neg_ac = ac;
    negExpansion(&neg_ac);
    var neg_bd = bd;
    negExpansion(&neg_bd);

    // cda = cd + da + ac
    const cdalen = fastExpansionSumZeroElim(temp8a[0..temp8alen], &ac, &cda);
    // dab = da + ab + bd
    const temp8blen = fastExpansionSumZeroElim(&da, &ab, &temp8b);
    const dablen = fastExpansionSumZeroElim(temp8b[0..temp8blen], &bd, &dab);

    // abc = ab + bc - ac
    const t1len = fastExpansionSumZeroElim(&ab, &bc, &temp8a);
    const abclen = fastExpansionSumZeroElim(temp8a[0..t1len], &neg_ac, &abc);

    // bcd = bc + cd - bd
    const t2len = fastExpansionSumZeroElim(&bc, &cd, &temp8b);
    const bcdlen = fastExpansionSumZeroElim(temp8b[0..t2len], &neg_bd, &bcd);

    // Lift and accumulate: adet - bdet + cdet - ddet
    var det24x: [48]f64 = undefined;
    var det24y: [48]f64 = undefined;
    var det48x: [96]f64 = undefined;
    var det48y: [96]f64 = undefined;
    var adet: [192]f64 = undefined;
    var bdet: [192]f64 = undefined;
    var cdet: [192]f64 = undefined;
    var ddet: [192]f64 = undefined;

    const axlen = scaleExpansionZeroElim(bcd[0..bcdlen], pa.x, &det24x);
    const ax2len = scaleExpansionZeroElim(det24x[0..axlen], pa.x, &det48x);
    const aylen = scaleExpansionZeroElim(bcd[0..bcdlen], pa.y, &det24y);
    const ay2len = scaleExpansionZeroElim(det24y[0..aylen], pa.y, &det48y);
    const alen = fastExpansionSumZeroElim(det48x[0..ax2len], det48y[0..ay2len], &adet);

    const bxlen = scaleExpansionZeroElim(cda[0..cdalen], pb.x, &det24x);
    const bx2len = scaleExpansionZeroElim(det24x[0..bxlen], -pb.x, &det48x);
    const bylen = scaleExpansionZeroElim(cda[0..cdalen], pb.y, &det24y);
    const by2len = scaleExpansionZeroElim(det24y[0..bylen], -pb.y, &det48y);
    const blen = fastExpansionSumZeroElim(det48x[0..bx2len], det48y[0..by2len], &bdet);

    const cxlen = scaleExpansionZeroElim(dab[0..dablen], pc.x, &det24x);
    const cx2len = scaleExpansionZeroElim(det24x[0..cxlen], pc.x, &det48x);
    const cylen = scaleExpansionZeroElim(dab[0..dablen], pc.y, &det24y);
    const cy2len = scaleExpansionZeroElim(det24y[0..cylen], pc.y, &det48y);
    const clen = fastExpansionSumZeroElim(det48x[0..cx2len], det48y[0..cy2len], &cdet);

    const dxlen = scaleExpansionZeroElim(abc[0..abclen], pd.x, &det24x);
    const dx2len = scaleExpansionZeroElim(det24x[0..dxlen], -pd.x, &det48x);
    const dylen = scaleExpansionZeroElim(abc[0..abclen], pd.y, &det24y);
    const dy2len = scaleExpansionZeroElim(det24y[0..dylen], -pd.y, &det48y);
    const dlen = fastExpansionSumZeroElim(det48x[0..dx2len], det48y[0..dy2len], &ddet);

    var abdet: [384]f64 = undefined;
    var cddet: [384]f64 = undefined;
    var totdet: [768]f64 = undefined;
    const ablen = fastExpansionSumZeroElim(adet[0..alen], bdet[0..blen], &abdet);
    const cdlen = fastExpansionSumZeroElim(cdet[0..clen], ddet[0..dlen], &cddet);
    const totlen = fastExpansionSumZeroElim(abdet[0..ablen], cddet[0..cdlen], &totdet);

    return totdet[totlen - 1];
}

/// Exact 2D incircle predicate.
/// Assuming (a, b, c) are oriented counter-clockwise, returns > 0 if d is strictly
/// inside the circumcircle of (a, b, c), < 0 if strictly outside, 0 if cocircular.
pub fn incircle(a: Vec2, b: Vec2, c: Vec2, d: Vec2) f64 {
    const adx = a.x - d.x;
    const bdx = b.x - d.x;
    const cdx = c.x - d.x;
    const ady = a.y - d.y;
    const bdy = b.y - d.y;
    const cdy = c.y - d.y;

    const bdxcdy = bdx * cdy;
    const cdxbdy = cdx * bdy;
    const alift = adx * adx + ady * ady;

    const cdxady = cdx * ady;
    const adxcdy = adx * cdy;
    const blift = bdx * bdx + bdy * bdy;

    const adxbdy = adx * bdy;
    const bdxady = bdx * ady;
    const clift = cdx * cdx + cdy * cdy;

    const det = alift * (bdxcdy - cdxbdy) + blift * (cdxady - adxcdy) + clift * (adxbdy - bdxady);
    const permanent = (@abs(bdxcdy) + @abs(cdxbdy)) * alift +
        (@abs(cdxady) + @abs(adxcdy)) * blift +
        (@abs(adxbdy) + @abs(bdxady)) * clift;

    const errbound = ICCERRBOUND_A * permanent;
    if (det > errbound or -det > errbound) return det;

    // Exact fallback using translated coordinates when possible, or original coordinates
    return incircleExact(a, b, c, d);
}

pub fn circumcircle(a: Vec2, b: Vec2, c: Vec2) ?Circumcircle {
    const bx = b.x - a.x;
    const by = b.y - a.y;
    const cx = c.x - a.x;
    const cy = c.y - a.y;

    const d = 2.0 * (bx * cy - by * cx);
    if (@abs(d) < 1.0e-15) return null;

    const b_sq = bx * bx + by * by;
    const c_sq = cx * cx + cy * cy;

    const ux = (cy * b_sq - by * c_sq) / d;
    const uy = (bx * c_sq - cx * b_sq) / d;

    const r_sq = ux * ux + uy * uy;
    return .{
        .center = .{ .x = a.x + ux, .y = a.y + uy },
        .radius_sq = r_sq,
        .radius = @sqrt(r_sq),
    };
}

pub fn segmentsProperlyIntersect(a: Vec2, b: Vec2, c: Vec2, d: Vec2) bool {
    const o1 = orient2d(a, b, c);
    const o2 = orient2d(a, b, d);
    if ((o1 >= 0.0 and o2 >= 0.0) or (o1 <= 0.0 and o2 <= 0.0)) return false;

    const o3 = orient2d(c, d, a);
    const o4 = orient2d(c, d, b);
    return (o3 > 0.0 and o4 < 0.0) or (o3 < 0.0 and o4 > 0.0);
}

pub fn pointInContour(p: Vec2, pts: []const Vec2) bool {
    var inside = false;
    const n = pts.len;
    if (n < 3) return false;
    var j: usize = n - 1;
    for (0..n) |i| {
        const pi = pts[i];
        const pj = pts[j];
        const cond_y = (pi.y > p.y) != (pj.y > p.y);
        if (cond_y) {
            // Use exact orient2d to determine ray crossing without division when possible
            if (pj.y > pi.y) {
                if (orient2d(pi, pj, p) > 0.0) inside = !inside;
            } else {
                if (orient2d(pj, pi, p) > 0.0) inside = !inside;
            }
        }
        j = i;
    }
    return inside;
}

pub const F64x4 = @Vector(4, f64);

/// SIMD batch evaluation of 4 orient2d determinants using @Vector(4, f64).
pub fn batchOrient2d4(
    ax: F64x4,
    ay: F64x4,
    bx: F64x4,
    by: F64x4,
    cx: F64x4,
    cy: F64x4,
) F64x4 {
    const acx = ax - cx;
    const bcy = by - cy;
    const acy = ay - cy;
    const bcx = bx - cx;
    return acx * bcy - acy * bcx;
}

/// SIMD batch evaluation of 4 squared distances using @Vector(4, f64).
pub fn batchDistSq4(px: F64x4, py: F64x4, qx: F64x4, qy: F64x4) F64x4 {
    const dx = px - qx;
    const dy = py - qy;
    return dx * dx + dy * dy;
}

/// SIMD batch evaluation of 4 object-angle cosines cos(2 * theta) = dot(p-c, q-c) / (|p-c| * |q-c|).
pub fn batchObjectAngleCos4(
    cx: F64x4,
    cy: F64x4,
    px: F64x4,
    py: F64x4,
    qx: F64x4,
    qy: F64x4,
) F64x4 {
    const ux = px - cx;
    const uy = py - cy;
    const vx = qx - cx;
    const vy = qy - cy;
    const dot_uv = ux * vx + uy * vy;
    const len_u_sq = ux * ux + uy * uy;
    const len_v_sq = vx * vx + vy * vy;
    const denom = @sqrt(len_u_sq * len_v_sq);
    const eps: F64x4 = @splat(1.0e-18);
    const safe_denom = @max(denom, eps);
    const raw = dot_uv / safe_denom;
    const lo: F64x4 = @splat(-1.0);
    const hi: F64x4 = @splat(1.0);
    return @min(hi, @max(lo, raw));
}
