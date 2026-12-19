const std = @import("std");
const affinity = @import("affinity.zig");

inline fn vecDot4(a: []const f32, b: []const f32) f32 {
    const n = a.len;
    var acc: @Vector(4, f32) = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const va: @Vector(4, f32) = a[i..][0..4].*;
        const vb: @Vector(4, f32) = b[i..][0..4].*;
        acc = @mulAdd(@Vector(4, f32), va, vb, acc);
    }
    var sum = @reduce(.Add, acc);
    while (i < n) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

inline fn vecAxpy4(y: []f32, alpha: f32, x: []const f32) void {
    const n = y.len;
    const va: @Vector(4, f32) = @splat(alpha);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: @Vector(4, f32) = x[i..][0..4].*;
        const vy: @Vector(4, f32) = y[i..][0..4].*;
        y[i..][0..4].* = @mulAdd(@Vector(4, f32), va, vx, vy);
    }
    while (i < n) : (i += 1) {
        y[i] += alpha * x[i];
    }
}

/// Diagonalizes an `m x m` symmetric matrix `T` via Cyclic Jacobi rotations.
/// Overwrites `T` with eigenvalues on diagonal and stores orthonormal eigenvectors in `V` (`m x m`, row-major).
fn jacobiSymmetricEigensolver(m: usize, t_mat: []f64, v_mat: []f64) void {
    for (0..m) |i| {
        for (0..m) |j| {
            v_mat[i * m + j] = if (i == j) 1.0 else 0.0;
        }
    }

    const max_sweeps: usize = 40;
    for (0..max_sweeps) |_| {
        var max_off: f64 = 0.0;
        var p_max: usize = 0;
        var q_max: usize = 1;

        for (0..m) |p| {
            for (p + 1..m) |q| {
                const a_pq = @abs(t_mat[p * m + q]);
                if (a_pq > max_off) {
                    max_off = a_pq;
                    p_max = p;
                    q_max = q;
                }
            }
        }
        if (max_off < 1.0e-12) break;

        const p = p_max;
        const q = q_max;
        const app = t_mat[p * m + p];
        const aqq = t_mat[q * m + q];
        const apq = t_mat[p * m + q];

        const tau = (aqq - app) / (2.0 * apq);
        const t = if (tau >= 0.0)
            1.0 / (tau + @sqrt(1.0 + tau * tau))
        else
            -1.0 / (-tau + @sqrt(1.0 + tau * tau));
        const c = 1.0 / @sqrt(1.0 + t * t);
        const s = t * c;

        t_mat[p * m + p] = app - t * apq;
        t_mat[q * m + q] = aqq + t * apq;
        t_mat[p * m + q] = 0.0;
        t_mat[q * m + p] = 0.0;

        for (0..m) |r| {
            if (r == p or r == q) continue;
            const arp = t_mat[r * m + p];
            const arq = t_mat[r * m + q];
            const nrp = c * arp - s * arq;
            const nrq = s * arp + c * arq;
            t_mat[r * m + p] = nrp;
            t_mat[p * m + r] = nrp;
            t_mat[r * m + q] = nrq;
            t_mat[q * m + r] = nrq;
        }

        for (0..m) |r| {
            const vrp = v_mat[r * m + p];
            const vrq = v_mat[r * m + q];
            v_mat[r * m + p] = c * vrp - s * vrq;
            v_mat[r * m + q] = s * vrp + c * vrq;
        }
    }
}

pub const SpectralEmbedding = struct {
    n: usize,
    k: usize,
    top_eigenvalues: []f32,
    rows: []f32, // [n * k] row-normalized spectral embedding Y
};

/// Runs Lanczos tridiagonalization with full modified Gram-Schmidt reorthogonalization
/// on `A = D^{-1/2} W D^{-1/2}` stored in secondary memory `$spec_mem`, extracts the
/// top-K eigenvectors, and row-normalizes U into Y (Ng-Jordan-Weiss step 4).
pub fn computeSpectralEmbedding(
    alloc: std.mem.Allocator,
    n: usize,
    k: usize,
    m_steps: usize,
    seed: u64,
) !SpectralEmbedding {
    const m = @min(m_steps, n);
    const q_basis = try alloc.alloc(f32, m * n); // m vectors of length n
    const w_vec = try alloc.alloc(f32, n);
    const alpha = try alloc.alloc(f64, m);
    const beta = try alloc.alloc(f64, m);
    @memset(alpha, 0.0);
    @memset(beta, 0.0);

    // Deterministic unit-norm starting vector q_0
    var rng = affinity.Rng.init(seed);
    const q0 = q_basis[0..n];
    for (q0) |*x| {
        x.* = rng.nextUnit() - 0.5;
    }
    const q0_norm = @sqrt(vecDot4(q0, q0));
    const inv_q0 = 1.0 / q0_norm;
    for (q0) |*x| x.* *= inv_q0;

    var actual_m: usize = 0;
    for (0..m) |j| {
        const qj = q_basis[j * n ..][0..n];
        // w = A * q_j using multi-memory relaxed-SIMD matvec
        affinity.spec_mem_matvec(@intCast(n), @intFromPtr(qj.ptr), @intFromPtr(w_vec.ptr));

        if (j > 0) {
            const q_prev = q_basis[(j - 1) * n ..][0..n];
            vecAxpy4(w_vec, @floatCast(-beta[j - 1]), q_prev);
        }

        const a_j = vecDot4(qj, w_vec);
        alpha[j] = @as(f64, a_j);
        vecAxpy4(w_vec, -a_j, qj);

        // Full reorthogonalization (two passes of Modified Gram-Schmidt)
        for (0..2) |_| {
            for (0..j + 1) |r| {
                const qr = q_basis[r * n ..][0..n];
                const proj = vecDot4(qr, w_vec);
                vecAxpy4(w_vec, -proj, qr);
            }
        }

        actual_m = j + 1;
        if (j + 1 < m) {
            const b_j = @sqrt(@max(vecDot4(w_vec, w_vec), 0.0));
            beta[j] = @as(f64, b_j);
            if (b_j < 1.0e-7) {
                // Lucky Krylov invariant subspace breakdown: restart orthogonal vector
                const q_next = q_basis[(j + 1) * n ..][0..n];
                for (q_next) |*x| x.* = rng.nextUnit() - 0.5;
                for (0..j + 1) |r| {
                    const qr = q_basis[r * n ..][0..n];
                    const proj = vecDot4(qr, q_next);
                    vecAxpy4(q_next, -proj, qr);
                }
                const nrm = @sqrt(@max(vecDot4(q_next, q_next), 1.0e-12));
                for (q_next) |*x| x.* /= nrm;
            } else {
                const q_next = q_basis[(j + 1) * n ..][0..n];
                const inv_b = 1.0 / b_j;
                for (0..n) |i| q_next[i] = w_vec[i] * inv_b;
            }
        }
    }

    // Build dense tridiagonal matrix T (actual_m x actual_m) and solve with Jacobi
    const t_mat = try alloc.alloc(f64, actual_m * actual_m);
    const v_mat = try alloc.alloc(f64, actual_m * actual_m);
    @memset(t_mat, 0.0);
    for (0..actual_m) |i| {
        t_mat[i * actual_m + i] = alpha[i];
        if (i + 1 < actual_m) {
            t_mat[i * actual_m + (i + 1)] = beta[i];
            t_mat[(i + 1) * actual_m + i] = beta[i];
        }
    }
    jacobiSymmetricEigensolver(actual_m, t_mat, v_mat);

    // Sort eigenvalues descending to select top-K eigenvectors of A (= bottom-K of L_sym)
    const order = try alloc.alloc(usize, actual_m);
    for (0..actual_m) |i| order[i] = i;
    for (0..actual_m) |i| {
        var best = i;
        for (i + 1..actual_m) |j| {
            if (t_mat[order[j] * actual_m + order[j]] > t_mat[order[best] * actual_m + order[best]]) {
                best = j;
            }
        }
        const tmp = order[i];
        order[i] = order[best];
        order[best] = tmp;
    }

    const top_evals = try alloc.alloc(f32, k);
    for (0..k) |c| {
        top_evals[c] = @floatCast(t_mat[order[c] * actual_m + order[c]]);
    }

    // Project Ritz vectors U = Q * V[:, top_k] and row-normalize into Y
    const rows = try alloc.alloc(f32, n * k);
    @memset(rows, 0.0);
    for (0..n) |i| {
        var norm2: f32 = 0.0;
        for (0..k) |c| {
            const col_idx = order[c];
            var sum: f64 = 0.0;
            for (0..actual_m) |r| {
                sum += @as(f64, q_basis[r * n + i]) * v_mat[r * actual_m + col_idx];
            }
            const u_ic: f32 = @floatCast(sum);
            rows[i * k + c] = u_ic;
            norm2 += u_ic * u_ic;
        }
        const inv_nrm = 1.0 / @sqrt(norm2 + 1.0e-12);
        for (0..k) |c| {
            rows[i * k + c] *= inv_nrm;
        }
    }

    return .{
        .n = n,
        .k = k,
        .top_eigenvalues = top_evals,
        .rows = rows,
    };
}
