const std = @import("std");
const Allocator = std.mem.Allocator;

const Vec4 = @Vector(4, f64);

pub const Mat = struct {
    rows: usize,
    cols: usize,
    data: []f64,

    pub fn init(alloc: Allocator, rows: usize, cols: usize) !Mat {
        const data = try alloc.alloc(f64, rows * cols);
        @memset(data, 0.0);
        return .{ .rows = rows, .cols = cols, .data = data };
    }

    pub fn initIdentity(alloc: Allocator, n: usize) !Mat {
        const m = try init(alloc, n, n);
        for (0..n) |i| {
            m.data[i * n + i] = 1.0;
        }
        return m;
    }

    pub fn clone(self: Mat, alloc: Allocator) !Mat {
        const data = try alloc.alloc(f64, self.data.len);
        @memcpy(data, self.data);
        return .{ .rows = self.rows, .cols = self.cols, .data = data };
    }

    pub inline fn at(self: Mat, r: usize, c: usize) f64 {
        return self.data[r * self.cols + c];
    }

    pub inline fn set(self: Mat, r: usize, c: usize, val: f64) void {
        self.data[r * self.cols + c] = val;
    }

    pub inline fn row(self: Mat, r: usize) []f64 {
        const start = r * self.cols;
        return self.data[start .. start + self.cols];
    }

    pub inline fn rowConst(self: Mat, r: usize) []const f64 {
        const start = r * self.cols;
        return self.data[start .. start + self.cols];
    }
};

/// Computes the dot product of two equal-length slices using 4-wide f64 SIMD vectors.
pub fn simdDot(a: []const f64, b: []const f64) f64 {
    std.debug.assert(a.len == b.len);
    var acc: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= a.len) : (i += 4) {
        const va: Vec4 = a[i..][0..4].*;
        const vb: Vec4 = b[i..][0..4].*;
        acc += va * vb;
    }
    var sum: f64 = @reduce(.Add, acc);
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

/// Applies an orthogonal Jacobi rotation (c, s) to rows `x` and `y` in-place via SIMD:
///   x' = c * x - s * y
///   y' = s * x + c * y
pub fn simdRotatePair(x: []f64, y: []f64, c: f64, s: f64) void {
    std.debug.assert(x.len == y.len);
    const vc: Vec4 = @splat(c);
    const vs: Vec4 = @splat(s);
    var i: usize = 0;
    while (i + 4 <= x.len) : (i += 4) {
        const vx: Vec4 = x[i..][0..4].*;
        const vy: Vec4 = y[i..][0..4].*;
        const nx = vc * vx - vs * vy;
        const ny = vs * vx + vc * vy;
        x[i..][0..4].* = nx;
        y[i..][0..4].* = ny;
    }
    while (i < x.len) : (i += 1) {
        const xi = x[i];
        const yi = y[i];
        x[i] = c * xi - s * yi;
        y[i] = s * xi + c * yi;
    }
}

pub fn transpose(alloc: Allocator, m: Mat) !Mat {
    const out = try Mat.init(alloc, m.cols, m.rows);
    for (0..m.rows) |r| {
        const src = m.rowConst(r);
        for (0..m.cols) |c| {
            out.data[c * m.rows + r] = src[c];
        }
    }
    return out;
}

/// Computes C = A * B using SIMD dot products over transposed B rows.
pub fn matmul(alloc: Allocator, a: Mat, b: Mat) !Mat {
    std.debug.assert(a.cols == b.rows);
    const bt = try transpose(alloc, b);
    defer alloc.free(bt.data);

    const out = try Mat.init(alloc, a.rows, b.cols);
    for (0..a.rows) |r| {
        const a_row = a.rowConst(r);
        const out_row = out.row(r);
        for (0..b.cols) |c| {
            out_row[c] = simdDot(a_row, bt.rowConst(c));
        }
    }
    return out;
}

/// Computes C = A^T * B using SIMD dot products.
pub fn matmulAtB(alloc: Allocator, a: Mat, b: Mat) !Mat {
    std.debug.assert(a.rows == b.rows);
    const at = try transpose(alloc, a);
    defer alloc.free(at.data);
    const bt = try transpose(alloc, b);
    defer alloc.free(bt.data);

    const out = try Mat.init(alloc, a.cols, b.cols);
    for (0..a.cols) |r| {
        const at_row = at.rowConst(r);
        const out_row = out.row(r);
        for (0..b.cols) |c| {
            out_row[c] = simdDot(at_row, bt.rowConst(c));
        }
    }
    return out;
}

pub const CenteredData = struct {
    centered_t: Mat,
    means: []f64,
};

/// Computes column means of `x` (N x D) and returns centered transpose (D x N)
/// so each feature column becomes a contiguous slice for SIMD covariance loops.
pub fn centerAndTranspose(alloc: Allocator, x: Mat) !CenteredData {
    const n = x.rows;
    const d = x.cols;
    const means = try alloc.alloc(f64, d);
    @memset(means, 0.0);

    for (0..n) |r| {
        const xr = x.rowConst(r);
        for (0..d) |c| {
            means[c] += xr[c];
        }
    }
    const inv_n = 1.0 / @as(f64, @floatFromInt(n));
    for (0..d) |c| {
        means[c] *= inv_n;
    }

    const ct = try Mat.init(alloc, d, n);
    for (0..n) |r| {
        const xr = x.rowConst(r);
        for (0..d) |c| {
            ct.data[c * n + r] = xr[c] - means[c];
        }
    }
    return .{ .centered_t = ct, .means = means };
}

/// Centers `x` (N x D) using precomputed training `means` (length D).
pub fn centerWithMeans(alloc: Allocator, x: Mat, means: []const f64) !Mat {
    std.debug.assert(x.cols == means.len);
    const out = try Mat.init(alloc, x.rows, x.cols);
    for (0..x.rows) |r| {
        const xr = x.rowConst(r);
        const orow = out.row(r);
        for (0..x.cols) |c| {
            orow[c] = xr[c] - means[c];
        }
    }
    return out;
}

/// Computes sample covariance / cross-covariance (1 / (N - 1)) * Xt * Yt^T
/// where Xt is (p x N) and Yt is (q x N).
pub fn sampleCovariance(alloc: Allocator, xt: Mat, yt: Mat, n_samples: usize) !Mat {
    std.debug.assert(xt.cols == n_samples and yt.cols == n_samples);
    const inv_dof = 1.0 / @as(f64, @floatFromInt(n_samples - 1));
    const cov = try Mat.init(alloc, xt.rows, yt.rows);
    const same = (xt.data.ptr == yt.data.ptr and xt.rows == yt.rows);

    for (0..xt.rows) |i| {
        const xi = xt.rowConst(i);
        const start_j = if (same) i else 0;
        for (start_j..yt.rows) |j| {
            const val = simdDot(xi, yt.rowConst(j)) * inv_dof;
            cov.set(i, j, val);
            if (same and i != j) {
                cov.set(j, i, val);
            }
        }
    }
    return cov;
}

pub fn addRidgeInPlace(c: Mat, lambda: f64) void {
    std.debug.assert(c.rows == c.cols);
    for (0..c.rows) |i| {
        c.data[i * c.cols + i] += lambda;
    }
}

pub const EigenResult = struct {
    evals: []f64,
    evecs: Mat,
};

fn canonicalizeColumnSign(m: Mat, col: usize) void {
    var max_abs: f64 = 0.0;
    var sign_neg = false;
    for (0..m.rows) |r| {
        const v = m.at(r, col);
        const av = @abs(v);
        if (av > max_abs) {
            max_abs = av;
            sign_neg = (v < 0.0);
        }
    }
    if (sign_neg) {
        for (0..m.rows) |r| {
            m.set(r, col, -m.at(r, col));
        }
    }
}

/// Cyclic symmetric Jacobi eigendecomposition: A = V * diag(evals) * V^T.
/// Eigenvalues and corresponding eigenvectors are sorted descending.
pub fn jacobiEigenSymmetric(alloc: Allocator, a_in: Mat) !EigenResult {
    std.debug.assert(a_in.rows == a_in.cols);
    const n = a_in.rows;
    const a = try a_in.clone(alloc);
    defer alloc.free(a.data);

    const v = try Mat.initIdentity(alloc, n);
    const evals = try alloc.alloc(f64, n);

    var diag_sq: f64 = 0.0;
    for (0..n) |i| {
        const d = a.at(i, i);
        diag_sq += d * d;
    }
    const scale = @max(1.0, @sqrt(diag_sq));
    const tol = 1e-13 * scale;

    const max_sweeps: usize = 64;
    for (0..max_sweeps) |_| {
        var max_off: f64 = 0.0;
        for (0..n) |p| {
            for ((p + 1)..n) |q| {
                const av = @abs(a.at(p, q));
                if (av > max_off) max_off = av;
            }
        }
        if (max_off <= tol) break;

        for (0..n) |p| {
            for ((p + 1)..n) |q| {
                const apq = a.at(p, q);
                if (@abs(apq) <= tol * 0.1) continue;

                const app = a.at(p, p);
                const aqq = a.at(q, q);
                const tau = (aqq - app) / (2.0 * apq);
                const t = if (tau >= 0.0)
                    1.0 / (tau + @sqrt(1.0 + tau * tau))
                else
                    -1.0 / (-tau + @sqrt(1.0 + tau * tau));
                const c = 1.0 / @sqrt(1.0 + t * t);
                const s = t * c;

                a.set(p, p, app - t * apq);
                a.set(q, q, aqq + t * apq);
                a.set(p, q, 0.0);
                a.set(q, p, 0.0);

                for (0..n) |k| {
                    if (k == p or k == q) continue;
                    const akp = a.at(k, p);
                    const akq = a.at(k, q);
                    const nkp = c * akp - s * akq;
                    const nkq = s * akp + c * akq;
                    a.set(k, p, nkp);
                    a.set(p, k, nkp);
                    a.set(k, q, nkq);
                    a.set(q, k, nkq);
                }

                for (0..n) |k| {
                    const vkp = v.at(k, p);
                    const vkq = v.at(k, q);
                    v.set(k, p, c * vkp - s * vkq);
                    v.set(k, q, s * vkp + c * vkq);
                }
            }
        }
    }

    for (0..n) |i| {
        evals[i] = a.at(i, i);
    }

    // Sort eigenvalues descending
    for (0..n) |i| {
        var best = i;
        for ((i + 1)..n) |j| {
            if (evals[j] > evals[best]) best = j;
        }
        if (best != i) {
            const tmp = evals[i];
            evals[i] = evals[best];
            evals[best] = tmp;
            for (0..n) |r| {
                const tv = v.at(r, i);
                v.set(r, i, v.at(r, best));
                v.set(r, best, tv);
            }
        }
        canonicalizeColumnSign(v, i);
    }

    return .{ .evals = evals, .evecs = v };
}

/// Computes C^{-1/2} = V * diag(1 / sqrt(evals)) * V^T from symmetric eigendecomposition.
pub fn inverseSqrtSym(alloc: Allocator, eig: EigenResult) !Mat {
    const n = eig.evals.len;
    const v_scaled = try Mat.init(alloc, n, n);
    defer alloc.free(v_scaled.data);

    for (0..n) |c| {
        const lam = @max(eig.evals[c], 1e-12);
        const inv_sqrt = 1.0 / @sqrt(lam);
        for (0..n) |r| {
            v_scaled.set(r, c, eig.evecs.at(r, c) * inv_sqrt);
        }
    }

    // V_scaled * V^T: each entry (i, j) is simdDot(v_scaled.row(i), eig.evecs.row(j))
    const out = try Mat.init(alloc, n, n);
    for (0..n) |i| {
        const vs_row = v_scaled.rowConst(i);
        for (i..n) |j| {
            const val = simdDot(vs_row, eig.evecs.rowConst(j));
            out.set(i, j, val);
            if (i != j) out.set(j, i, val);
        }
    }
    return out;
}

pub const SvdResult = struct {
    u: Mat,
    s: []f64,
    v: Mat,
};

fn swapRows(m: Mat, r1: usize, r2: usize) void {
    if (r1 == r2) return;
    const row1 = m.row(r1);
    const row2 = m.row(r2);
    for (0..m.cols) |c| {
        const tmp = row1[c];
        row1[c] = row2[c];
        row2[c] = tmp;
    }
}

/// Computes thin SVD T = U * diag(s) * V^T via one-sided Hestenes-Jacobi rotations
/// with SIMD column-pair inner products and SIMD column rotations.
pub fn jacobiSvd(alloc: Allocator, t_in: Mat) !SvdResult {
    if (t_in.rows < t_in.cols) {
        const tt = try transpose(alloc, t_in);
        defer alloc.free(tt.data);
        const res_t = try jacobiSvdTall(alloc, tt);
        return .{ .u = res_t.v, .s = res_t.s, .v = res_t.u };
    }
    return jacobiSvdTall(alloc, t_in);
}

fn jacobiSvdTall(alloc: Allocator, t_in: Mat) !SvdResult {
    const m = t_in.rows;
    const n = t_in.cols;
    std.debug.assert(m >= n);

    // Store columns of W and V as contiguous rows in wt (n x m) and vt (n x n).
    const wt = try transpose(alloc, t_in);
    defer alloc.free(wt.data);
    const vt = try Mat.initIdentity(alloc, n);
    defer alloc.free(vt.data);

    const eps_tol = 1e-13;
    const max_sweeps: usize = 64;

    for (0..max_sweeps) |_| {
        var rotated = false;
        for (0..n) |i| {
            const wi = wt.row(i);
            const vi = vt.row(i);
            for ((i + 1)..n) |j| {
                const wj = wt.row(j);
                const vj = vt.row(j);

                const alpha = simdDot(wi, wi);
                const beta = simdDot(wj, wj);
                const gamma = simdDot(wi, wj);

                const denom_norm = @sqrt(alpha * beta);
                if (denom_norm <= 1e-30 or @abs(gamma) <= eps_tol * denom_norm) {
                    continue;
                }

                rotated = true;
                const tau = (beta - alpha) / (2.0 * gamma);
                const t = if (tau >= 0.0)
                    1.0 / (tau + @sqrt(1.0 + tau * tau))
                else
                    -1.0 / (-tau + @sqrt(1.0 + tau * tau));
                const c = 1.0 / @sqrt(1.0 + t * t);
                const s = t * c;

                simdRotatePair(wi, wj, c, s);
                simdRotatePair(vi, vj, c, s);
            }
        }
        if (!rotated) break;
    }

    const sigma = try alloc.alloc(f64, n);
    for (0..n) |j| {
        const wj = wt.rowConst(j);
        sigma[j] = @sqrt(simdDot(wj, wj));
    }

    // Sort singular values descending and permute rows of wt and vt together.
    for (0..n) |i| {
        var best = i;
        for ((i + 1)..n) |j| {
            if (sigma[j] > sigma[best]) best = j;
        }
        if (best != i) {
            const tmp = sigma[i];
            sigma[i] = sigma[best];
            sigma[best] = tmp;
            swapRows(wt, i, best);
            swapRows(vt, i, best);
        }
    }

    // Normalize left singular vectors U_t (rows of wt) and canonicalize signs.
    for (0..n) |j| {
        const uj = wt.row(j);
        const vj = vt.row(j);
        if (sigma[j] > 1e-13) {
            const inv_s = 1.0 / sigma[j];
            for (0..m) |r| {
                uj[r] *= inv_s;
            }
        } else {
            // Complete orthonormal basis via modified Gram-Schmidt on a standard basis vector.
            var found = false;
            for (0..m) |cand| {
                @memset(uj, 0.0);
                uj[cand] = 1.0;
                for (0..j) |prev| {
                    const uprev = wt.rowConst(prev);
                    const dot = simdDot(uj, uprev);
                    for (0..m) |r| {
                        uj[r] -= dot * uprev[r];
                    }
                }
                const norm = @sqrt(simdDot(uj, uj));
                if (norm > 1e-6) {
                    const inv_norm = 1.0 / norm;
                    for (0..m) |r| {
                        uj[r] *= inv_norm;
                    }
                    found = true;
                    break;
                }
            }
            if (!found) @memset(uj, 0.0);
        }

        // Canonicalize sign of uj (and flip vj together to preserve U * S * V^T).
        var max_abs: f64 = 0.0;
        var sign_neg = false;
        for (0..m) |r| {
            const av = @abs(uj[r]);
            if (av > max_abs) {
                max_abs = av;
                sign_neg = (uj[r] < 0.0);
            }
        }
        if (sign_neg) {
            for (0..m) |r| uj[r] = -uj[r];
            for (0..n) |r| vj[r] = -vj[r];
        }
    }

    const u = try transpose(alloc, wt);
    const v = try transpose(alloc, vt);
    return .{ .u = u, .s = sigma, .v = v };
}

pub fn frobeniusNorm(m: Mat) f64 {
    return @sqrt(simdDot(m.data, m.data));
}

pub fn frobeniusNormDiff(a: Mat, b: Mat) f64 {
    std.debug.assert(a.rows == b.rows and a.cols == b.cols);
    var acc: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= a.data.len) : (i += 4) {
        const va: Vec4 = a.data[i..][0..4].*;
        const vb: Vec4 = b.data[i..][0..4].*;
        const d = va - vb;
        acc += d * d;
    }
    var sum: f64 = @reduce(.Add, acc);
    while (i < a.data.len) : (i += 1) {
        const d = a.data[i] - b.data[i];
        sum += d * d;
    }
    return @sqrt(sum);
}

pub fn frobeniusNormDiffIdentity(m: Mat) f64 {
    std.debug.assert(m.rows == m.cols);
    var sum: f64 = 0.0;
    for (0..m.rows) |r| {
        for (0..m.cols) |c| {
            const target: f64 = if (r == c) 1.0 else 0.0;
            const d = m.at(r, c) - target;
            sum += d * d;
        }
    }
    return @sqrt(sum);
}

/// Computes Pearson correlation between two equal-length sample vectors using SIMD dot products.
pub fn pearsonCorrelation(x: []const f64, y: []const f64) f64 {
    std.debug.assert(x.len == y.len and x.len > 1);
    var sx: f64 = 0.0;
    var sy: f64 = 0.0;
    for (0..x.len) |i| {
        sx += x[i];
        sy += y[i];
    }
    const n_f: f64 = @floatFromInt(x.len);
    const mx = sx / n_f;
    const my = sy / n_f;

    const vmx: Vec4 = @splat(mx);
    const vmy: Vec4 = @splat(my);
    var acc_xy: Vec4 = @splat(0.0);
    var acc_xx: Vec4 = @splat(0.0);
    var acc_yy: Vec4 = @splat(0.0);

    var i: usize = 0;
    while (i + 4 <= x.len) : (i += 4) {
        const dx: Vec4 = x[i..][0..4].* - vmx;
        const dy: Vec4 = y[i..][0..4].* - vmy;
        acc_xy += dx * dy;
        acc_xx += dx * dx;
        acc_yy += dy * dy;
    }
    var sxy: f64 = @reduce(.Add, acc_xy);
    var sxx: f64 = @reduce(.Add, acc_xx);
    var syy: f64 = @reduce(.Add, acc_yy);
    while (i < x.len) : (i += 1) {
        const dx = x[i] - mx;
        const dy = y[i] - my;
        sxy += dx * dy;
        sxx += dx * dx;
        syy += dy * dy;
    }
    const denom = @sqrt(sxx * syy);
    if (denom <= 1e-15) return 0.0;
    return sxy / denom;
}
