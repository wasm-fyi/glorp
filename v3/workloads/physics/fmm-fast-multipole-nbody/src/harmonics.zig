const std = @import("std");
const types = @import("types.zig");

const Complex = types.Complex;
const Expansion = types.Expansion;
const SExpansion = types.SExpansion;
const ORDER = types.ORDER;
const MAX_S_ORDER = types.MAX_S_ORDER;
const nmIdx = types.nmIdx;

/// Fetch X_n^m for signed m in [-n, n] using Hermitian symmetry X_n^{-m} = (-1)^m conj(X_n^m).
pub inline fn getSigned(arr: []const Complex, n: usize, m: isize) Complex {
    if (m >= 0) {
        return arr[nmIdx(n, @intCast(m))];
    } else {
        const am: usize = @intCast(-m);
        const v = arr[nmIdx(n, am)];
        if ((am & 1) == 1) {
            return .{ .re = -v.re, .im = v.im };
        } else {
            return .{ .re = v.re, .im = -v.im };
        }
    }
}

/// Evaluate regular solid harmonics R_n^m(x, y, z) for 0 <= m <= n <= ORDER
/// Cartesian recurrence (Dehnen 2014):
///   R_0^0 = 1
///   R_m^m = -(x + i y) / (2m) * R_{m-1}^{m-1}
///   R_{m+1}^m = z * R_m^m
///   (n^2 - m^2) R_n^m = (2n - 1) z R_{n-1}^m - r^2 R_{n-2}^m
pub fn evalRegular(x: f64, y: f64, z: f64) Expansion {
    var r: Expansion = .{};
    const r2 = x * x + y * y + z * z;
    const xy = Complex{ .re = x, .im = y };

    r.c[0] = .{ .re = 1.0, .im = 0.0 };

    // Diagonal terms R_m^m
    var m: usize = 1;
    while (m <= ORDER) : (m += 1) {
        const prev = r.c[nmIdx(m - 1, m - 1)];
        const factor = -1.0 / @as(f64, @floatFromInt(2 * m));
        r.c[nmIdx(m, m)] = prev.mul(xy).scale(factor);
    }

    // Sub-diagonal R_{m+1}^m and vertical recurrence R_n^m
    m = 0;
    while (m < ORDER) : (m += 1) {
        r.c[nmIdx(m + 1, m)] = r.c[nmIdx(m, m)].scale(z);
        var n: usize = m + 2;
        while (n <= ORDER) : (n += 1) {
            const denom = @as(f64, @floatFromInt(n * n - m * m));
            const c1 = @as(f64, @floatFromInt(2 * n - 1)) * z;
            const t1 = r.c[nmIdx(n - 1, m)].scale(c1);
            const t2 = r.c[nmIdx(n - 2, m)].scale(r2);
            r.c[nmIdx(n, m)] = t1.sub(t2).scale(1.0 / denom);
        }
    }
    return r;
}

/// Evaluate irregular solid harmonics S_n^m(x, y, z) for 0 <= m <= n <= MAX_S_ORDER
/// Cartesian recurrence:
///   S_0^0 = 1 / r
///   S_m^m = -(2m - 1) * (x + i y) / r^2 * S_{m-1}^{m-1}
///   S_{m+1}^m = (2m + 1) * z / r^2 * S_m^m
///   S_n^m = ((2n - 1) z S_{n-1}^m - ((n - 1)^2 - m^2) S_{n-2}^m) / r^2
pub fn evalIrregular(x: f64, y: f64, z: f64) SExpansion {
    var s: SExpansion = .{};
    const r2 = x * x + y * y + z * z;
    const inv_r2 = 1.0 / r2;
    const inv_r = @sqrt(inv_r2);
    const xy_inv_r2 = Complex{ .re = x * inv_r2, .im = y * inv_r2 };
    const z_inv_r2 = z * inv_r2;

    s.c[0] = .{ .re = inv_r, .im = 0.0 };

    // Diagonal S_m^m
    var m: usize = 1;
    while (m <= MAX_S_ORDER) : (m += 1) {
        const prev = s.c[nmIdx(m - 1, m - 1)];
        const factor = -@as(f64, @floatFromInt(2 * m - 1));
        s.c[nmIdx(m, m)] = prev.mul(xy_inv_r2).scale(factor);
    }

    // Sub-diagonal and vertical recurrence
    m = 0;
    while (m < MAX_S_ORDER) : (m += 1) {
        const f1 = @as(f64, @floatFromInt(2 * m + 1)) * z_inv_r2;
        s.c[nmIdx(m + 1, m)] = s.c[nmIdx(m, m)].scale(f1);
        var n: usize = m + 2;
        while (n <= MAX_S_ORDER) : (n += 1) {
            const c1 = @as(f64, @floatFromInt(2 * n - 1)) * z_inv_r2;
            const c2 = @as(f64, @floatFromInt((n - 1) * (n - 1) - m * m)) * inv_r2;
            const t1 = s.c[nmIdx(n - 1, m)].scale(c1);
            const t2 = s.c[nmIdx(n - 2, m)].scale(c2);
            s.c[nmIdx(n, m)] = t1.sub(t2);
        }
    }
    return s;
}

/// P2M: Accumulate particle (dx, dy, dz) with mass q into cell multipole M.
/// M_n^m += q * conj(R_n^m(dx, dy, dz))
pub fn p2mAdd(m_exp: *Expansion, dx: f64, dy: f64, dz: f64, q: f64) void {
    const r = evalRegular(dx, dy, dz);
    for (0..types.NUM_TERMS) |idx| {
        m_exp.c[idx].re += q * r.c[idx].re;
        m_exp.c[idx].im -= q * r.c[idx].im;
    }
}

/// M2M: Shift child multipole to parent center where d = child_center - parent_center.
/// M_n^m(parent) += sum_{k=0..n} sum_{l=-k..k, |m-l|<=n-k} M_k^l(child) * conj(R_{n-k}^{m-l}(d))
pub fn m2mAdd(parent: *Expansion, child: *const Expansion, dx: f64, dy: f64, dz: f64) void {
    const r = evalRegular(dx, dy, dz);
    var n: usize = 0;
    while (n <= ORDER) : (n += 1) {
        var m: usize = 0;
        while (m <= n) : (m += 1) {
            var sum = Complex{};
            const mi: isize = @intCast(m);
            var k: usize = 0;
            while (k <= n) : (k += 1) {
                const nk = n - k;
                const ki: isize = @intCast(k);
                const nki: isize = @intCast(nk);
                const l_min = @max(-ki, mi - nki);
                const l_max = @min(ki, mi + nki);
                var l: isize = l_min;
                while (l <= l_max) : (l += 1) {
                    const mc = getSigned(&child.c, k, l);
                    const rt = getSigned(&r.c, nk, mi - l).conj();
                    sum = sum.add(mc.mul(rt));
                }
            }
            const idx = nmIdx(n, m);
            parent.c[idx] = parent.c[idx].add(sum);
        }
    }
}

/// M2L: Translate source multipole to target local expansion where r = target_center - source_center.
/// L_j^k(target) += (-1)^j * sum_{n=0..ORDER-j} sum_{m=-n..n} M_n^m(source) * S_{n+j}^{m+k}(r)
pub fn m2lAdd(target_l: *Expansion, source_m: *const Expansion, rx: f64, ry: f64, rz: f64) void {
    const s = evalIrregular(rx, ry, rz);
    var j: usize = 0;
    while (j <= ORDER) : (j += 1) {
        const sign: f64 = if ((j & 1) == 1) -1.0 else 1.0;
        var k: usize = 0;
        while (k <= j) : (k += 1) {
            var sum = Complex{};
            const ki: isize = @intCast(k);
            const n_max = ORDER - j;
            var n: usize = 0;
            while (n <= n_max) : (n += 1) {
                const ni: isize = @intCast(n);
                var m: isize = -ni;
                while (m <= ni) : (m += 1) {
                    const ms = getSigned(&source_m.c, n, m);
                    const sv = getSigned(&s.c, n + j, m + ki);
                    sum = sum.add(ms.mul(sv));
                }
            }
            const idx = nmIdx(j, k);
            target_l.c[idx].re += sign * sum.re;
            target_l.c[idx].im += sign * sum.im;
        }
    }
}

/// L2L: Shift parent local expansion to child center where d = child_center - parent_center.
/// L_j^k(child) += sum_{n=j..ORDER} sum_{m=-n..n, |m-k|<=n-j} L_n^m(parent) * conj(R_{n-j}^{m-k}(d))
pub fn l2lAdd(child_l: *Expansion, parent_l: *const Expansion, dx: f64, dy: f64, dz: f64) void {
    const r = evalRegular(dx, dy, dz);
    var j: usize = 0;
    while (j <= ORDER) : (j += 1) {
        var k: usize = 0;
        while (k <= j) : (k += 1) {
            var sum = Complex{};
            const ki: isize = @intCast(k);
            var n: usize = j;
            while (n <= ORDER) : (n += 1) {
                const nj = n - j;
                const ni: isize = @intCast(n);
                const nji: isize = @intCast(nj);
                const m_min = @max(-ni, ki - nji);
                const m_max = @min(ni, ki + nji);
                var m: isize = m_min;
                while (m <= m_max) : (m += 1) {
                    const lp = getSigned(&parent_l.c, n, m);
                    const rt = getSigned(&r.c, nj, m - ki).conj();
                    sum = sum.add(lp.mul(rt));
                }
            }
            const idx = nmIdx(j, k);
            child_l.c[idx] = child_l.c[idx].add(sum);
        }
    }
}

/// L2P: Evaluate potential Phi and gravitational acceleration a = +grad(Phi)
/// (for attractive gravity Phi = sum m_j / |x - x_j|, force per unit mass a = grad(Phi) = sum -m_j (x-x_j)/r^3).
/// Computes shifted L_0^0, L_1^0, L_1^1 at particle offset d = x_p - x_cell:
///   Phi = Re(L_0^0(x_p))
///   grad_x Phi = -Re(L_1^1(x_p)), grad_y Phi = -Im(L_1^1(x_p)), grad_z Phi = Re(L_1^0(x_p))
pub fn l2pEval(cell_l: *const Expansion, dx: f64, dy: f64, dz: f64) struct { pot: f64, ax: f64, ay: f64, az: f64 } {
    const r = evalRegular(dx, dy, dz);

    // L_0^0(x_p)
    var l00: f64 = 0.0;
    for (0..ORDER + 1) |n| {
        // m = 0 term
        l00 += cell_l.c[nmIdx(n, 0)].re * r.c[nmIdx(n, 0)].re;
        // m > 0 pairs: 2 * Re(L_n^m * conj(R_n^m))
        var m: usize = 1;
        while (m <= n) : (m += 1) {
            const idx = nmIdx(n, m);
            const lv = cell_l.c[idx];
            const rv = r.c[idx];
            l00 += 2.0 * (lv.re * rv.re + lv.im * rv.im);
        }
    }

    // L_1^0(x_p): j=1, k=0
    var l10: f64 = 0.0;
    for (1..ORDER + 1) |n| {
        const nj = n - 1;
        // m = 0
        l10 += cell_l.c[nmIdx(n, 0)].re * r.c[nmIdx(nj, 0)].re;
        // m > 0 up to nj
        var m: usize = 1;
        while (m <= nj) : (m += 1) {
            const lv = cell_l.c[nmIdx(n, m)];
            const rv = r.c[nmIdx(nj, m)];
            l10 += 2.0 * (lv.re * rv.re + lv.im * rv.im);
        }
    }

    // L_1^1(x_p): j=1, k=1
    var l11 = Complex{};
    for (1..ORDER + 1) |n| {
        const nj = n - 1;
        const ni: isize = @intCast(n);
        const nji: isize = @intCast(nj);
        const m_min = @max(-ni, 1 - nji);
        const m_max = @min(ni, 1 + nji);
        var m: isize = m_min;
        while (m <= m_max) : (m += 1) {
            const lv = getSigned(&cell_l.c, n, m);
            const rv = getSigned(&r.c, nj, m - 1).conj();
            l11 = l11.add(lv.mul(rv));
        }
    }

    return .{
        .pot = l00,
        .ax = -l11.re,
        .ay = -l11.im,
        .az = l10,
    };
}

test "FMM P2M->M2M->M2L->L2L->L2P matches exact 1/r potential and force" {
    // Source particle at (0.3, -0.2, 0.4) with mass 2.5, child center (0.2, -0.1, 0.3), parent (0, 0, 0)
    const sx: f64 = 0.3;
    const sy: f64 = -0.2;
    const sz: f64 = 0.4;
    const q: f64 = 2.5;

    const scx: f64 = 0.2;
    const scy: f64 = -0.1;
    const scz: f64 = 0.3;

    var m_child = Expansion{};
    p2mAdd(&m_child, sx - scx, sy - scy, sz - scz, q);

    var m_parent = Expansion{};
    m2mAdd(&m_parent, &m_child, scx, scy, scz);

    // Target parent at (5.0, -3.0, 4.0), target child at (5.2, -2.8, 3.9), target particle at (5.3, -2.7, 3.85)
    const tpx: f64 = 5.0;
    const tpy: f64 = -3.0;
    const tpz: f64 = 4.0;
    const tcx: f64 = 5.2;
    const tcy: f64 = -2.8;
    const tcz: f64 = 3.9;
    const tx: f64 = 5.3;
    const ty: f64 = -2.7;
    const tz: f64 = 3.85;

    var l_parent = Expansion{};
    m2lAdd(&l_parent, &m_parent, tpx, tpy, tpz);

    var l_child = Expansion{};
    l2lAdd(&l_child, &l_parent, tcx - tpx, tcy - tpy, tcz - tpz);

    const res = l2pEval(&l_child, tx - tcx, ty - tcy, tz - tcz);

    const dx = tx - sx;
    const dy = ty - sy;
    const dz = tz - sz;
    const r2 = dx * dx + dy * dy + dz * dz;
    const r = @sqrt(r2);
    const exact_pot = q / r;
    const exact_ax = -q * dx / (r2 * r);
    const exact_ay = -q * dy / (r2 * r);
    const exact_az = -q * dz / (r2 * r);

    try std.testing.expectApproxEqRel(exact_pot, res.pot, 1e-4);
    try std.testing.expectApproxEqRel(exact_ax, res.ax, 1e-3);
    try std.testing.expectApproxEqRel(exact_ay, res.ay, 1e-3);
    try std.testing.expectApproxEqRel(exact_az, res.az, 1e-3);
}

