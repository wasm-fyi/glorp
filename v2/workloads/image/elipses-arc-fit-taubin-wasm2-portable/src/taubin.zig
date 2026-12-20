const std = @import("std");
const arcs_mod = @import("arcs.zig");

pub const FittedEllipse = struct {
    cx: f32,
    cy: f32,
    rx: f32,
    ry: f32,
    theta: f32,
    inliers: u32,
    sampson_rms: f32,
};

/// Solve 6x6 symmetric positive-definite Cholesky: A = L * L^T
fn cholesky6(a: [6][6]f64, l_out: *[6][6]f64) bool {
    var l = std.mem.zeroes([6][6]f64);
    for (0..6) |i| {
        for (0..i + 1) |j| {
            var sum = a[i][j];
            for (0..j) |k| {
                sum -= l[i][k] * l[j][k];
            }
            if (i == j) {
                if (sum <= 1e-14) return false;
                l[i][j] = @sqrt(sum);
            } else {
                l[i][j] = sum / l[j][j];
            }
        }
    }
    l_out.* = l;
    return true;
}

/// Invert 6x6 lower triangular matrix L
fn invertLower6(l: [6][6]f64) [6][6]f64 {
    var inv = std.mem.zeroes([6][6]f64);
    for (0..6) |i| {
        inv[i][i] = 1.0 / l[i][i];
        for (0..i) |j| {
            var sum: f64 = 0.0;
            for (j..i) |k| {
                sum -= l[i][k] * inv[k][j];
            }
            inv[i][j] = sum / l[i][i];
        }
    }
    return inv;
}

/// Symmetric 6x6 Jacobi eigensolver returning eigenvalues + column eigenvectors
fn jacobiSym6(mat_in: [6][6]f64, evals: *[6]f64, evecs: *[6][6]f64) void {
    var a = mat_in;
    var v = std.mem.zeroes([6][6]f64);
    for (0..6) |i| v[i][i] = 1.0;

    for (0..40) |_| {
        var p: usize = 0;
        var q: usize = 1;
        var max_off: f64 = 0.0;
        for (0..6) |i| {
            for (i + 1..6) |j| {
                const av = @abs(a[i][j]);
                if (av > max_off) {
                    max_off = av;
                    p = i;
                    q = j;
                }
            }
        }
        if (max_off < 1e-13) break;

        const app = a[p][p];
        const aqq = a[q][q];
        const apq = a[p][q];
        const tau = (aqq - app) / (2.0 * apq);
        const t = if (tau >= 0.0)
            1.0 / (tau + @sqrt(1.0 + tau * tau))
        else
            -1.0 / (-tau + @sqrt(1.0 + tau * tau));
        const c = 1.0 / @sqrt(1.0 + t * t);
        const s = t * c;

        a[p][p] = app - t * apq;
        a[q][q] = aqq + t * apq;
        a[p][q] = 0.0;
        a[q][p] = 0.0;

        for (0..6) |k| {
            if (k == p or k == q) continue;
            const akp = a[k][p];
            const akq = a[k][q];
            a[k][p] = c * akp - s * akq;
            a[p][k] = a[k][p];
            a[k][q] = s * akp + c * akq;
            a[q][k] = a[k][q];
        }

        for (0..6) |k| {
            const vkp = v[k][p];
            const vkq = v[k][q];
            v[k][p] = c * vkp - s * vkq;
            v[k][q] = s * vkp + c * vkq;
        }
    }

    for (0..6) |i| evals[i] = a[i][i];
    evecs.* = v;
}

/// Taubin algebraic ellipse fit on a subset of edge points.
/// Solves generalized eigensystem M * theta = lambda * N * theta.
pub fn fitTaubinEllipse(points: []const arcs_mod.Point2D) ?FittedEllipse {
    if (points.len < 10) return null;

    var mx: f64 = 0.0;
    var my: f64 = 0.0;
    for (points) |p| {
        mx += p.x;
        my += p.y;
    }
    const inv_n = 1.0 / @as(f64, @floatFromInt(points.len));
    mx *= inv_n;
    my *= inv_n;

    var var_sum: f64 = 0.0;
    for (points) |p| {
        const dx = p.x - mx;
        const dy = p.y - my;
        var_sum += dx * dx + dy * dy;
    }
    const scale = @sqrt(var_sum * inv_n) + 1e-6;
    const inv_s = 1.0 / scale;

    // Build normalized 6x6 scatter matrix M and gradient norm matrix N
    var m_mat = std.mem.zeroes([6][6]f64);
    var n_mat = std.mem.zeroes([6][6]f64);

    for (points) |p| {
        const x = (p.x - mx) * inv_s;
        const y = (p.y - my) * inv_s;
        const d = [6]f64{ x * x, x * y, y * y, x, y, 1.0 };
        const jx = [6]f64{ 2.0 * x, y, 0.0, 1.0, 0.0, 0.0 };
        const jy = [6]f64{ 0.0, x, 2.0 * y, 0.0, 1.0, 0.0 };

        for (0..6) |r| {
            for (r..6) |c| {
                m_mat[r][c] += d[r] * d[c];
                n_mat[r][c] += jx[r] * jx[c] + jy[r] * jy[c];
            }
        }
    }

    for (0..6) |r| {
        for (0..r) |c| {
            m_mat[r][c] = m_mat[c][r];
            n_mat[r][c] = n_mat[c][r];
        }
        m_mat[r][r] *= inv_n;
        n_mat[r][r] *= inv_n;
        for (r + 1..6) |c| {
            m_mat[r][c] *= inv_n;
            m_mat[c][r] = m_mat[r][c];
            n_mat[r][c] *= inv_n;
            n_mat[c][r] = n_mat[r][c];
        }
    }

    // Small Tikhonov ridge ensures N is strictly SPD even on short arcs
    for (0..6) |i| {
        n_mat[i][i] += 1e-9;
    }

    var l_mat: [6][6]f64 = undefined;
    if (!cholesky6(n_mat, &l_mat)) return null;
    const l_inv = invertLower6(l_mat);

    // Transform to standard eigenproblem: S = L^-1 * M * L^-T
    var tmp = std.mem.zeroes([6][6]f64);
    for (0..6) |i| {
        for (0..6) |j| {
            var s: f64 = 0.0;
            for (0..6) |k| s += l_inv[i][k] * m_mat[k][j];
            tmp[i][j] = s;
        }
    }
    var s_mat = std.mem.zeroes([6][6]f64);
    for (0..6) |i| {
        for (0..6) |j| {
            var s: f64 = 0.0;
            for (0..6) |k| s += tmp[i][k] * l_inv[j][k];
            s_mat[i][j] = s;
        }
    }

    var evals: [6]f64 = undefined;
    var evecs: [6][6]f64 = undefined;
    jacobiSym6(s_mat, &evals, &evecs);

    // Pick eigenvector with smallest non-negative eigenvalue satisfying 4ac - b^2 > 0
    var best_k: ?usize = null;
    var best_ev: f64 = 1e30;
    for (0..6) |col| {
        var theta = std.mem.zeroes([6]f64);
        for (0..6) |i| {
            var s: f64 = 0.0;
            for (0..6) |r| s += l_inv[r][i] * evecs[r][col];
            theta[i] = s;
        }
        const disc = 4.0 * theta[0] * theta[2] - theta[1] * theta[1];
        if (disc > 1e-12 and evals[col] >= -1e-12 and evals[col] < best_ev) {
            best_ev = evals[col];
            best_k = col;
        }
    }

    const col = best_k orelse return null;
    var t = std.mem.zeroes([6]f64);
    for (0..6) |i| {
        var s: f64 = 0.0;
        for (0..6) |r| s += l_inv[r][i] * evecs[r][col];
        t[i] = s;
    }

    // Extract normalized ellipse geometry, then unscale back to pixel coordinates
    var a = t[0];
    var b = t[1];
    var c = t[2];
    var d = t[3];
    var e = t[4];
    var f = t[5];
    if (a < 0.0) {
        a = -a;
        b = -b;
        c = -c;
        d = -d;
        e = -e;
        f = -f;
    }

    const denom = b * b - 4.0 * a * c;
    if (denom >= -1e-12) return null;

    const x0_n = (2.0 * c * d - b * e) / denom;
    const y0_n = (2.0 * a * e - b * d) / denom;

    const num = 2.0 * (a * e * e + c * d * d + f * b * b - b * d * e - a * c * f);
    const term = @sqrt((a - c) * (a - c) + b * b);
    const q1 = num / (denom * (term - (a + c)));
    const q2 = num / (denom * (-term - (a + c)));
    if (q1 <= 0.0 or q2 <= 0.0) return null;

    var rx = @sqrt(q1) * scale;
    var ry = @sqrt(q2) * scale;
    var angle = 0.5 * std.math.atan2(b, a - c);
    if (rx < ry) {
        const sw = rx;
        rx = ry;
        ry = sw;
        angle += std.math.pi * 0.5;
    }
    while (angle > std.math.pi * 0.5) angle -= std.math.pi;
    while (angle <= -std.math.pi * 0.5) angle += std.math.pi;

    if (rx < 4.0 or rx > 80.0 or ry < 3.0 or ry > 80.0) return null;

    const cx = mx + x0_n * scale;
    const cy = my + y0_n * scale;
    if (cx < 0.0 or cy < 0.0 or cx > 128.0 or cy > 128.0) return null;

    // Sampson algebraic error check across all arc points
    const ct = @cos(angle);
    const st = @sin(angle);
    var err_sq_sum: f64 = 0.0;
    var inliers: u32 = 0;
    for (points) |p| {
        const dx = @as(f64, p.x) - cx;
        const dy = @as(f64, p.y) - cy;
        const xr = dx * ct + dy * st;
        const yr = -dx * st + dy * ct;
        const dist = (@sqrt((xr * xr) / (rx * rx) + (yr * yr) / (ry * ry)) - 1.0) * @min(rx, ry);
        if (@abs(dist) <= 2.2) {
            inliers += 1;
        }
        err_sq_sum += dist * dist;
    }

    const rms: f32 = @floatCast(@sqrt(err_sq_sum * inv_n));
    if (inliers < 10 or rms > 2.8) return null;

    return .{
        .cx = @floatCast(cx),
        .cy = @floatCast(cy),
        .rx = @floatCast(rx),
        .ry = @floatCast(ry),
        .theta = @floatCast(angle),
        .inliers = inliers,
        .sampson_rms = rms,
    };
}

/// Group compatible arcs (or fit single long arcs) and deduplicate merged ellipses.
pub fn detectEllipsesFromArcs(
    alloc: std.mem.Allocator,
    arc_res: arcs_mod.ArcExtractionResult,
) ![]FittedEllipse {
    var candidates = try alloc.alloc(FittedEllipse, 128);
    var n_cand: usize = 0;

    // Single-arc fits for curved arcs with >= 18 points
    for (arc_res.arcs) |a| {
        if (a.len >= 18 and n_cand < candidates.len) {
            const slice = arc_res.points[a.start .. a.start + a.len];
            if (fitTaubinEllipse(slice)) |ell| {
                candidates[n_cand] = ell;
                n_cand += 1;
            }
        }
    }

    // Pairwise arc-support grouping for complementary arcs
    var combined = try alloc.alloc(arcs_mod.Point2D, arc_res.points.len);
    for (arc_res.arcs, 0..) |a, i| {
        for (arc_res.arcs[i + 1 ..]) |b| {
            const dx = b.cx - a.cx;
            const dy = b.cy - a.cy;
            const dist2 = dx * dx + dy * dy;
            if (dist2 < 16.0 or dist2 > 3600.0) continue;

            const len_c = a.len + b.len;
            @memcpy(combined[0..a.len], arc_res.points[a.start .. a.start + a.len]);
            @memcpy(combined[a.len..len_c], arc_res.points[b.start .. b.start + b.len]);

            if (fitTaubinEllipse(combined[0..len_c])) |ell| {
                if (ell.sampson_rms < 1.8 and n_cand < candidates.len) {
                    candidates[n_cand] = ell;
                    n_cand += 1;
                }
            }
        }
    }

    // Non-maximum suppression: keep highest-inlier non-duplicate ellipses
    var kept = try alloc.alloc(FittedEllipse, 32);
    var n_kept: usize = 0;

    // Sort candidates by inliers descending
    var i: usize = 1;
    while (i < n_cand) : (i += 1) {
        const key = candidates[i];
        var j: usize = i;
        while (j > 0 and candidates[j - 1].inliers < key.inliers) : (j -= 1) {
            candidates[j] = candidates[j - 1];
        }
        candidates[j] = key;
    }

    for (candidates[0..n_cand]) |cand| {
        var dup = false;
        for (kept[0..n_kept]) |k| {
            const dc = @abs(cand.cx - k.cx) + @abs(cand.cy - k.cy);
            const dr = @abs(cand.rx - k.rx) + @abs(cand.ry - k.ry);
            if (dc < 5.0 and dr < 5.0) {
                dup = true;
                break;
            }
        }
        if (!dup and n_kept < kept.len) {
            kept[n_kept] = cand;
            n_kept += 1;
        }
    }

    return kept[0..n_kept];
}
