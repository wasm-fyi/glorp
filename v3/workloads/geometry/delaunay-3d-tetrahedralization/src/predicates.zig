const std = @import("std");

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

    pub inline fn init(x: f64, y: f64, z: f64) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }
};

pub const PredicateStats = struct {
    orient3d_calls: u64 = 0,
    orient3d_exact: u64 = 0,
    insphere_calls: u64 = 0,
    insphere_exact: u64 = 0,
    sos_tiebreaks: u64 = 0,
};

const EPSILON: f64 = 1.1102230246251565e-16; // 2^-53
const SPLITTER: f64 = 134217729.0; // 2^27 + 1
const O3D_ERRBOUND_A: f64 = (7.0 + 56.0 * EPSILON) * EPSILON;
const ISP_ERRBOUND_A: f64 = (16.0 + 224.0 * EPSILON) * EPSILON;

const Pair = struct { hi: f64, lo: f64 };

inline fn twoSum(a: f64, b: f64) Pair {
    const x = a + b;
    const bvirt = x - a;
    const avirt = x - bvirt;
    const bround = b - bvirt;
    const around = a - avirt;
    return .{ .hi = x, .lo = around + bround };
}

inline fn twoDiff(a: f64, b: f64) Pair {
    const x = a - b;
    const bvirt = a - x;
    const avirt = x + bvirt;
    const bround = bvirt - b;
    const around = a - avirt;
    return .{ .hi = x, .lo = around + bround };
}

inline fn split(a: f64) Pair {
    const c = SPLITTER * a;
    const abig = c - a;
    const ahi = c - abig;
    const alo = a - ahi;
    return .{ .hi = ahi, .lo = alo };
}

inline fn twoProduct(a: f64, b: f64) Pair {
    const x = a * b;
    const sa = split(a);
    const sb = split(b);
    const err1 = x - (sa.hi * sb.hi);
    const err2 = err1 - (sa.lo * sb.hi);
    const err3 = err2 - (sa.hi * sb.lo);
    const y = (sa.lo * sb.lo) - err3;
    return .{ .hi = x, .lo = y };
}

/// Exact 4-component difference of two products: a*b - c*d (Shewchuk Two_Two_Diff).
fn twoProductDiff(a: f64, b: f64, c: f64, d: f64, out: *[4]f64) usize {
    const p1 = twoProduct(a, b);
    const p2 = twoProduct(c, d);
    const e1 = [2]f64{ p1.lo, p1.hi };
    const e2 = [2]f64{ -p2.lo, -p2.hi };
    return expansionSumZeroElim(&e1, &e2, out);
}

/// Exact expansion sum eliminating zero components (Shewchuk fast_expansion_sum_zeroelim).
fn expansionSumZeroElim(e: []const f64, f: []const f64, h: []f64) usize {
    const elen = e.len;
    const flen = f.len;
    if (elen == 0) {
        var idx: usize = 0;
        for (f) |v| {
            if (v != 0.0) {
                h[idx] = v;
                idx += 1;
            }
        }
        return idx;
    }
    if (flen == 0) {
        var idx: usize = 0;
        for (e) |v| {
            if (v != 0.0) {
                h[idx] = v;
                idx += 1;
            }
        }
        return idx;
    }

    var eindex: usize = 0;
    var findex: usize = 0;
    var hindex: usize = 0;

    var enow = e[0];
    var fnow = f[0];
    var q: f64 = undefined;

    if ((fnow > enow) == (fnow > -enow)) {
        q = enow;
        eindex += 1;
    } else {
        q = fnow;
        findex += 1;
    }

    if (eindex < elen and findex < flen) {
        enow = e[eindex];
        fnow = f[findex];
        var s: Pair = undefined;
        if ((fnow > enow) == (fnow > -enow)) {
            s = twoSum(enow, q);
            eindex += 1;
        } else {
            s = twoSum(fnow, q);
            findex += 1;
        }
        q = s.hi;
        if (s.lo != 0.0) {
            h[hindex] = s.lo;
            hindex += 1;
        }
        while (eindex < elen and findex < flen) {
            enow = e[eindex];
            fnow = f[findex];
            if ((fnow > enow) == (fnow > -enow)) {
                s = twoSum(q, enow);
                eindex += 1;
            } else {
                s = twoSum(q, fnow);
                findex += 1;
            }
            q = s.hi;
            if (s.lo != 0.0) {
                h[hindex] = s.lo;
                hindex += 1;
            }
        }
    }

    while (eindex < elen) {
        const s = twoSum(q, e[eindex]);
        eindex += 1;
        q = s.hi;
        if (s.lo != 0.0) {
            h[hindex] = s.lo;
            hindex += 1;
        }
    }
    while (findex < flen) {
        const s = twoSum(q, f[findex]);
        findex += 1;
        q = s.hi;
        if (s.lo != 0.0) {
            h[hindex] = s.lo;
            hindex += 1;
        }
    }
    if (q != 0.0 or hindex == 0) {
        h[hindex] = q;
        hindex += 1;
    }
    return hindex;
}

/// Exact scale expansion eliminating zero components (Shewchuk scale_expansion_zeroelim).
fn scaleExpansionZeroElim(e: []const f64, b: f64, h: []f64) usize {
    if (e.len == 0 or b == 0.0) {
        h[0] = 0.0;
        return 1;
    }
    const sb = split(b);
    var hindex: usize = 0;

    // First component
    const p0 = twoProductSplit(e[0], b, sb);
    var q = p0.hi;
    if (p0.lo != 0.0) {
        h[hindex] = p0.lo;
        hindex += 1;
    }

    for (1..e.len) |i| {
        const p = twoProductSplit(e[i], b, sb);
        const s1 = twoSum(q, p.lo);
        if (s1.lo != 0.0) {
            h[hindex] = s1.lo;
            hindex += 1;
        }
        const s2 = twoSum(p.hi, s1.hi);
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

inline fn twoProductSplit(a: f64, b: f64, sb: Pair) Pair {
    const x = a * b;
    const sa = split(a);
    const err1 = x - (sa.hi * sb.hi);
    const err2 = err1 - (sa.lo * sb.hi);
    const err3 = err2 - (sa.hi * sb.lo);
    const y = (sa.lo * sb.lo) - err3;
    return .{ .hi = x, .lo = y };
}

fn negateSlice(s: []f64) void {
    for (s) |*v| v.* = -v.*;
}

fn expansionSign(e: []const f64) f64 {
    if (e.len == 0) return 0.0;
    // Most significant non-zero component determines exact sign in a non-overlapping expansion
    var i: usize = e.len;
    while (i > 0) {
        i -= 1;
        if (e[i] != 0.0) return e[i];
    }
    return 0.0;
}

/// Exact expansion for orient3d(a, b, c, d) = det([a-d, b-d, c-d]).
/// Returns exact length stored into `out` (max 192 components).
fn orient3dExactExp(a: Vec3, b: Vec3, c: Vec3, d: Vec3, out: *[192]f64) usize {
    var ab: [4]f64 = undefined;
    var bc: [4]f64 = undefined;
    var cd: [4]f64 = undefined;
    var da: [4]f64 = undefined;
    var ac: [4]f64 = undefined;
    var bd: [4]f64 = undefined;

    const ab_len = twoProductDiff(a.x, b.y, b.x, a.y, &ab);
    const bc_len = twoProductDiff(b.x, c.y, c.x, b.y, &bc);
    const cd_len = twoProductDiff(c.x, d.y, d.x, c.y, &cd);
    const da_len = twoProductDiff(d.x, a.y, a.x, d.y, &da);
    const ac_len = twoProductDiff(a.x, c.y, c.x, a.y, &ac);
    const bd_len = twoProductDiff(b.x, d.y, d.x, b.y, &bd);

    // Negated copies for subtractions
    var neg_ab: [4]f64 = ab;
    negateSlice(neg_ab[0..ab_len]);
    var neg_bc: [4]f64 = bc;
    negateSlice(neg_bc[0..bc_len]);
    var neg_cd: [4]f64 = cd;
    negateSlice(neg_cd[0..cd_len]);
    var neg_da: [4]f64 = da;
    negateSlice(neg_da[0..da_len]);
    var neg_ac: [4]f64 = ac;
    negateSlice(neg_ac[0..ac_len]);
    var neg_bd: [4]f64 = bd;
    negateSlice(neg_bd[0..bd_len]);

    // a_z * (bc + cd - bd)
    var t1: [8]f64 = undefined;
    var c_a: [12]f64 = undefined;
    const t1_len = expansionSumZeroElim(bc[0..bc_len], cd[0..cd_len], &t1);
    const ca_len = expansionSumZeroElim(t1[0..t1_len], neg_bd[0..bd_len], &c_a);
    var az_term: [24]f64 = undefined;
    const az_len = scaleExpansionZeroElim(c_a[0..ca_len], a.z, &az_term);

    // b_z * (-cd - da - ac)
    var t2: [8]f64 = undefined;
    var c_b: [12]f64 = undefined;
    const t2_len = expansionSumZeroElim(neg_cd[0..cd_len], neg_da[0..da_len], &t2);
    const cb_len = expansionSumZeroElim(t2[0..t2_len], neg_ac[0..ac_len], &c_b);
    var bz_term: [24]f64 = undefined;
    const bz_len = scaleExpansionZeroElim(c_b[0..cb_len], b.z, &bz_term);

    // c_z * (ab + bd + da)
    var t3: [8]f64 = undefined;
    var c_c: [12]f64 = undefined;
    const t3_len = expansionSumZeroElim(ab[0..ab_len], bd[0..bd_len], &t3);
    const cc_len = expansionSumZeroElim(t3[0..t3_len], da[0..da_len], &c_c);
    var cz_term: [24]f64 = undefined;
    const cz_len = scaleExpansionZeroElim(c_c[0..cc_len], c.z, &cz_term);

    // d_z * (ac - ab - bc)
    var t4: [8]f64 = undefined;
    var c_d: [12]f64 = undefined;
    const t4_len = expansionSumZeroElim(ac[0..ac_len], neg_ab[0..ab_len], &t4);
    const cd_tot_len = expansionSumZeroElim(t4[0..t4_len], neg_bc[0..bc_len], &c_d);
    var dz_term: [24]f64 = undefined;
    const dz_len = scaleExpansionZeroElim(c_d[0..cd_tot_len], d.z, &dz_term);

    var ab_sum: [48]f64 = undefined;
    var cd_sum: [48]f64 = undefined;
    const ab_sum_len = expansionSumZeroElim(az_term[0..az_len], bz_term[0..bz_len], &ab_sum);
    const cd_sum_len = expansionSumZeroElim(cz_term[0..cz_len], dz_term[0..dz_len], &cd_sum);
    return expansionSumZeroElim(ab_sum[0..ab_sum_len], cd_sum[0..cd_sum_len], out);
}

pub fn orient3dExact(a: Vec3, b: Vec3, c: Vec3, d: Vec3) f64 {
    var out: [192]f64 = undefined;
    const len = orient3dExactExp(a, b, c, d, &out);
    return expansionSign(out[0..len]);
}

/// Adaptive exact orient3d(a, b, c, d) = det([a-d, b-d, c-d]).
/// Fast IEEE-754 filter with Shewchuk error bound, escalating to exact expansion arithmetic.
pub fn orient3d(a: Vec3, b: Vec3, c: Vec3, d: Vec3, stats: *PredicateStats) f64 {
    stats.orient3d_calls += 1;

    const adx = a.x - d.x;
    const bdx = b.x - d.x;
    const cdx = c.x - d.x;
    const ady = a.y - d.y;
    const bdy = b.y - d.y;
    const cdy = c.y - d.y;
    const adz = a.z - d.z;
    const bdz = b.z - d.z;
    const cdz = c.z - d.z;

    const bdxcdy = bdx * cdy;
    const cdxbdy = cdx * bdy;
    const cdxady = cdx * ady;
    const adxcdy = adx * cdy;
    const adxbdy = adx * bdy;
    const bdxady = bdx * ady;

    const det = adz * (bdxcdy - cdxbdy) + bdz * (cdxady - adxcdy) + cdz * (adxbdy - bdxady);

    const permanent = (@abs(bdxcdy) + @abs(cdxbdy)) * @abs(adz) +
        (@abs(cdxady) + @abs(adxcdy)) * @abs(bdz) +
        (@abs(adxbdy) + @abs(bdxady)) * @abs(cdz);
    const errbound = O3D_ERRBOUND_A * permanent;
    if (det > errbound or -det > errbound) {
        return det;
    }

    stats.orient3d_exact += 1;
    return orient3dExact(a, b, c, d);
}

fn scaleByNormSq(cof: []const f64, p: Vec3, negate: bool, out: []f64) usize {
    var tx1: [384]f64 = undefined;
    var tx2: [768]f64 = undefined;
    var ty1: [384]f64 = undefined;
    var ty2: [768]f64 = undefined;
    var tz1: [384]f64 = undefined;
    var tz2: [768]f64 = undefined;

    const lx1 = scaleExpansionZeroElim(cof, p.x, &tx1);
    const lx2 = scaleExpansionZeroElim(tx1[0..lx1], p.x, &tx2);
    const ly1 = scaleExpansionZeroElim(cof, p.y, &ty1);
    const ly2 = scaleExpansionZeroElim(ty1[0..ly1], p.y, &ty2);
    const lz1 = scaleExpansionZeroElim(cof, p.z, &tz1);
    const lz2 = scaleExpansionZeroElim(tz1[0..lz1], p.z, &tz2);

    var sxy: [1536]f64 = undefined;
    const lxy = expansionSumZeroElim(tx2[0..lx2], ty2[0..ly2], &sxy);
    const ltot = expansionSumZeroElim(sxy[0..lxy], tz2[0..lz2], out);
    if (negate) {
        negateSlice(out[0..ltot]);
    }
    return ltot;
}

/// Exact arbitrary-precision insphere(a, b, c, d, e) via 5x5 Laplace expansion.
pub fn insphereExact(a: Vec3, b: Vec3, c: Vec3, d: Vec3, e: Vec3) f64 {
    var c0: [192]f64 = undefined;
    var c1: [192]f64 = undefined;
    var c2: [192]f64 = undefined;
    var c3: [192]f64 = undefined;
    var c4: [192]f64 = undefined;

    const l0 = orient3dExactExp(b, c, d, e, &c0);
    const l1 = orient3dExactExp(a, c, d, e, &c1);
    const l2 = orient3dExactExp(a, b, d, e, &c2);
    const l3 = orient3dExactExp(a, b, c, e, &c3);
    const l4 = orient3dExactExp(a, b, c, d, &c4);

    // Alternating cofactor signs along col 3: (-, +, -, +, -)
    var t0: [2304]f64 = undefined;
    var t1: [2304]f64 = undefined;
    var t2: [2304]f64 = undefined;
    var t3: [2304]f64 = undefined;
    var t4: [2304]f64 = undefined;

    const n0 = scaleByNormSq(c0[0..l0], a, true, &t0);
    const n1 = scaleByNormSq(c1[0..l1], b, false, &t1);
    const n2 = scaleByNormSq(c2[0..l2], c, true, &t2);
    const n3 = scaleByNormSq(c3[0..l3], d, false, &t3);
    const n4 = scaleByNormSq(c4[0..l4], e, true, &t4);

    var s01: [4608]f64 = undefined;
    var s23: [4608]f64 = undefined;
    var s0123: [9216]f64 = undefined;
    var s_all: [11520]f64 = undefined;

    const l01 = expansionSumZeroElim(t0[0..n0], t1[0..n1], &s01);
    const l23 = expansionSumZeroElim(t2[0..n2], t3[0..n3], &s23);
    const l0123 = expansionSumZeroElim(s01[0..l01], s23[0..l23], &s0123);
    const l_all = expansionSumZeroElim(s0123[0..l0123], t4[0..n4], &s_all);

    return expansionSign(s_all[0..l_all]);
}

/// Adaptive exact insphere(a, b, c, d, e) with Edelsbrunner-Mucke Simulation of Simplicity (SoS)
/// tie-breaking when 5 points are exactly cospherical.
/// Returns > 0 if `e` is inside the circumsphere of positively-oriented tet (a,b,c,d).
pub fn insphereSoS(
    pts: []const Vec3,
    ia: u32,
    ib: u32,
    ic: u32,
    id: u32,
    ie: u32,
    stats: *PredicateStats,
) i32 {
    stats.insphere_calls += 1;

    const a = pts[ia];
    const b = pts[ib];
    const c = pts[ic];
    const d = pts[id];
    const e = pts[ie];

    const aex = a.x - e.x;
    const bex = b.x - e.x;
    const cex = c.x - e.x;
    const dex = d.x - e.x;
    const aey = a.y - e.y;
    const bey = b.y - e.y;
    const cey = c.y - e.y;
    const dey = d.y - e.y;
    const aez = a.z - e.z;
    const bez = b.z - e.z;
    const cez = c.z - e.z;
    const dez = d.z - e.z;

    const aexbey = aex * bey;
    const bexaey = bex * aey;
    const ab = aexbey - bexaey;
    const bexcey = bex * cey;
    const cexbey = cex * bey;
    const bc = bexcey - cexbey;
    const cexdey = cex * dey;
    const dexcey = dex * cey;
    const cd = cexdey - dexcey;
    const dexaey = dex * aey;
    const aexdey = aex * dey;
    const da = dexaey - aexdey;
    const aexcey = aex * cey;
    const cexaey = cex * aey;
    const ac = aexcey - cexaey;
    const bexdey = bex * dey;
    const dexbey = dex * bey;
    const bd = bexdey - dexbey;

    const abc = aez * bc - bez * ac + cez * ab;
    const bcd = bez * cd - cez * bd + dez * bc;
    const cda = cez * da + dez * ac + aez * cd;
    const dab = dez * ab + aez * bd + bez * da;

    const alift = aex * aex + aey * aey + aez * aez;
    const blift = bex * bex + bey * bey + bez * bez;
    const clift = cex * cex + cey * cey + cez * cez;
    const dlift = dex * dex + dey * dey + dez * dez;

    const det = (dlift * abc - clift * dab) + (blift * cda - alift * bcd);

    const aezplus = @abs(aez);
    const bezplus = @abs(bez);
    const cezplus = @abs(cez);
    const dezplus = @abs(dez);
    const aexbeyplus = @abs(aexbey);
    const bexaeyplus = @abs(bexaey);
    const bexceyplus = @abs(bexcey);
    const cexbeyplus = @abs(cexbey);
    const cexdeyplus = @abs(cexdey);
    const dexceyplus = @abs(dexcey);
    const dexaeyplus = @abs(dexaey);
    const aexdeyplus = @abs(aexdey);
    const aexceyplus = @abs(aexcey);
    const cexaeyplus = @abs(cexaey);
    const bexdeyplus = @abs(bexdey);
    const dexbeyplus = @abs(dexbey);

    const permanent = ((cexdeyplus + dexceyplus) * bezplus +
        (dexbeyplus + bexdeyplus) * cezplus +
        (bexceyplus + cexbeyplus) * dezplus) * alift +
        ((dexaeyplus + aexdeyplus) * cezplus +
            (aexceyplus + cexaeyplus) * dezplus +
            (cexdeyplus + dexceyplus) * aezplus) * blift +
        ((aexbeyplus + bexaeyplus) * dezplus +
            (bexdeyplus + dexbeyplus) * aezplus +
            (dexaeyplus + aexdeyplus) * bezplus) * clift +
        ((bexceyplus + cexbeyplus) * aezplus +
            (cexaeyplus + aexceyplus) * bezplus +
            (aexbeyplus + bexaeyplus) * cezplus) * dlift;

    const errbound = ISP_ERRBOUND_A * permanent;
    if (det > errbound) return 1;
    if (-det > errbound) return -1;

    stats.insphere_exact += 1;
    const exact = insphereExact(a, b, c, d, e);
    if (exact > 0.0) return 1;
    if (exact < 0.0) return -1;

    // Exact cospherical degeneracy -> Simulation of Simplicity (SoS) symbolic perturbation!
    stats.sos_tiebreaks += 1;
    const ids = [5]u32{ ia, ib, ic, id, ie };
    var order = [5]usize{ 0, 1, 2, 3, 4 };
    // Insertion sort 5 positions by ascending vertex ID
    for (1..5) |i| {
        const key = order[i];
        var j: usize = i;
        while (j > 0 and ids[order[j - 1]] > ids[key]) {
            order[j] = order[j - 1];
            j -= 1;
        }
        order[j] = key;
    }

    for (order) |r| {
        // Compute cofactor of w_r = (-1)^(r+3) * orient3dExact(other 4 in original order)
        var four: [4]Vec3 = undefined;
        var k: usize = 0;
        for (0..5) |idx| {
            if (idx != r) {
                four[k] = pts[ids[idx]];
                k += 1;
            }
        }
        const o = orient3dExact(four[0], four[1], four[2], four[3]);
        if (o != 0.0) {
            const neg = ((r + 3) & 1) == 1;
            const signed = if (neg) -o else o;
            return if (signed > 0.0) 1 else -1;
        }
    }
    return -1;
}
