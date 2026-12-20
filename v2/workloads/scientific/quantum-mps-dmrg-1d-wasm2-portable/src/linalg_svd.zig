const std = @import("std");
const cs = @import("complex_simd.zig");
const C64 = cs.C64;
const Vec2f = cs.Vec2f;

/// Thin SVD result: A (m x n) = U (m x r) * diag(S[0..r]) * Vh (r x n), r = min(m, n)
pub const SvdResult = struct {
    m: usize,
    n: usize,
    r: usize,
    u: []C64,  // m x r row-major
    s: []f64,  // length r, sorted descending
    vh: []C64, // r x n row-major
};

/// Full Complex One-Sided Jacobi SVD for arbitrary m x n complex matrices.
/// Uses exact unitary 2x2 Jacobi rotations on column pairs to orthogonalize A*V = U*S.
/// Handles m < n by decomposing A^H and conjugating U <-> V.
pub fn svdComplex(
    alloc: std.mem.Allocator,
    a_in: []const C64,
    m: usize,
    n: usize,
) !SvdResult {
    if (m < n) {
        // Compute SVD of A^H (n x m) = U_t * S * Vh_t
        // Then A = (Vh_t)^H * S * (U_t)^H
        const ah = try alloc.alloc(C64, n * m);
        for (0..m) |i| {
            for (0..n) |j| {
                ah[j * m + i] = a_in[i * n + j].conj();
            }
        }
        const sub = try svdTallComplex(alloc, ah, n, m);
        const r = sub.r;
        const u_out = try alloc.alloc(C64, m * r);
        const vh_out = try alloc.alloc(C64, r * n);
        // u_out = (sub.vh)^H  (m x r)
        for (0..m) |i| {
            for (0..r) |k| {
                u_out[i * r + k] = sub.vh[k * m + i].conj();
            }
        }
        // vh_out = (sub.u)^H  (r x n)
        for (0..r) |k| {
            for (0..n) |j| {
                vh_out[k * n + j] = sub.u[j * r + k].conj();
            }
        }
        return .{
            .m = m,
            .n = n,
            .r = r,
            .u = u_out,
            .s = sub.s,
            .vh = vh_out,
        };
    }
    return svdTallComplex(alloc, a_in, m, n);
}

/// Complex One-Sided Jacobi SVD for m >= n.
/// Stores columns contiguously in column-major working buffers `w` (n cols of len m)
/// and `v` (n cols of len n) for optimal SIMD inner-product & rotation throughput!
fn svdTallComplex(
    alloc: std.mem.Allocator,
    a_in: []const C64,
    m: usize,
    n: usize,
) !SvdResult {
    const w = try alloc.alloc(C64, n * m);
    const v = try alloc.alloc(C64, n * n);

    // Transpose input into column-major `w` and initialize `v = I_n`
    for (0..n) |j| {
        const col_w = w[j * m .. (j + 1) * m];
        for (0..m) |i| {
            col_w[i] = a_in[i * n + j];
        }
        const col_v = v[j * n .. (j + 1) * n];
        @memset(col_v, C64.zero);
        col_v[j] = C64.one;
    }

    const max_sweeps: usize = 40;
    const tol: f64 = 1.0e-13;

    var sweep: usize = 0;
    while (sweep < max_sweeps) : (sweep += 1) {
        var converged = true;
        for (0..n) |p| {
            const wp = w[p * m .. (p + 1) * m];
            const vp = v[p * n .. (p + 1) * n];
            var q: usize = p + 1;
            while (q < n) : (q += 1) {
                const wq = w[q * m .. (q + 1) * m];
                const vq = v[q * n .. (q + 1) * n];

                const alpha = cs.norm2(wp);
                const beta = cs.norm2(wq);
                const gamma = cs.innerProduct(wp, wq); // <wp, wq>
                const g_abs = gamma.abs();

                if (g_abs <= tol * std.math.sqrt(alpha * beta + 1.0e-300)) {
                    continue;
                }
                converged = false;

                // Phase factor e^{i*phi} = gamma / |gamma|
                // Real Jacobi angle solves 2x2 symmetric problem:
                //   [ alpha   |gamma| ]
                //   [ |gamma|  beta   ]
                const phase = gamma.scale(1.0 / g_abs);
                const phase_conj = phase.conj();

                const zeta = (beta - alpha) / (2.0 * g_abs);
                const sign_z: f64 = if (zeta >= 0.0) 1.0 else -1.0;
                const t = sign_z / (@abs(zeta) + std.math.sqrt(1.0 + zeta * zeta));
                const c = 1.0 / std.math.sqrt(1.0 + t * t);
                const s = c * t;

                // Unitary 2x2 rotation on columns (p, q):
                //   wp' = c * wp - s * conj(phase) * wq
                //   wq' = s * phase * wp + c * wq
                const sp = phase.scale(s);
                const spc = phase_conj.scale(s);
                const cv: Vec2f = @splat(c);

                for (0..m) |i| {
                    const a_i = wp[i];
                    const b_i = wq[i];
                    const new_p = C64.fromVec(a_i.toVec() * cv).sub(spc.mul(b_i));
                    const new_q = sp.mul(a_i).add(C64.fromVec(b_i.toVec() * cv));
                    wp[i] = new_p;
                    wq[i] = new_q;
                }
                for (0..n) |i| {
                    const a_i = vp[i];
                    const b_i = vq[i];
                    const new_p = C64.fromVec(a_i.toVec() * cv).sub(spc.mul(b_i));
                    const new_q = sp.mul(a_i).add(C64.fromVec(b_i.toVec() * cv));
                    vp[i] = new_p;
                    vq[i] = new_q;
                }
            }
        }
        if (converged) break;
    }

    // Extract singular values and sort column indices descending
    const sigma = try alloc.alloc(f64, n);
    const order = try alloc.alloc(usize, n);
    for (0..n) |j| {
        sigma[j] = std.math.sqrt(cs.norm2(w[j * m .. (j + 1) * m]));
        order[j] = j;
    }
    for (1..n) |i| {
        const key = order[i];
        const key_s = sigma[key];
        var j: usize = i;
        while (j > 0 and sigma[order[j - 1]] < key_s) : (j -= 1) {
            order[j] = order[j - 1];
        }
        order[j] = key;
    }

    const s_out = try alloc.alloc(f64, n);
    const u_out = try alloc.alloc(C64, m * n);
    const vh_out = try alloc.alloc(C64, n * n);

    for (0..n) |k| {
        const col_idx = order[k];
        const sv = sigma[col_idx];
        s_out[k] = sv;
        const w_col = w[col_idx * m .. (col_idx + 1) * m];
        const v_col = v[col_idx * n .. (col_idx + 1) * n];

        if (sv > 1.0e-14) {
            // Canonicalize phase of first significant component of U column for determinism
            var phase_fix = C64.one;
            for (0..m) |i| {
                const mag = w_col[i].abs();
                if (mag > 1.0e-12 * sv) {
                    phase_fix = w_col[i].conj().scale(1.0 / mag);
                    break;
                }
            }
            const inv_sv = 1.0 / sv;
            const scale_u = phase_fix.scale(inv_sv);
            const phase_conj = phase_fix.conj();
            for (0..m) |i| {
                u_out[i * n + k] = w_col[i].mul(scale_u);
            }
            for (0..n) |j| {
                vh_out[k * n + j] = v_col[j].conj().mul(phase_conj);
            }
        } else {
            for (0..m) |i| {
                u_out[i * n + k] = C64.zero;
            }
            for (0..n) |j| {
                vh_out[k * n + j] = v_col[j].conj();
            }
        }
    }

    return .{
        .m = m,
        .n = n,
        .r = n,
        .u = u_out,
        .s = s_out,
        .vh = vh_out,
    };
}

/// Real symmetric Jacobi eigensolver for small d x d matrices (used for 4x4 gates & Lanczos T)
pub fn eigRealSymmetric(
    a_in: []const f64,
    n: usize,
    evals: []f64,
    evecs: []f64, // n x n row-major; column k is eigenvector k
    work: []f64,  // n x n scratch
) void {
    @memcpy(work[0 .. n * n], a_in[0 .. n * n]);
    @memset(evecs[0 .. n * n], 0.0);
    for (0..n) |i| {
        evecs[i * n + i] = 1.0;
    }

    var sweep: usize = 0;
    while (sweep < 50) : (sweep += 1) {
        var max_off: f64 = 0.0;
        for (0..n) |p| {
            var q: usize = p + 1;
            while (q < n) : (q += 1) {
                const apq = work[p * n + q];
                const abs_apq = @abs(apq);
                if (abs_apq > max_off) max_off = abs_apq;
                if (abs_apq <= 1.0e-15) continue;

                const app = work[p * n + p];
                const aqq = work[q * n + q];
                const tau = (aqq - app) / (2.0 * apq);
                const sign_t: f64 = if (tau >= 0.0) 1.0 else -1.0;
                const t = sign_t / (@abs(tau) + std.math.sqrt(1.0 + tau * tau));
                const c = 1.0 / std.math.sqrt(1.0 + t * t);
                const s = t * c;

                work[p * n + p] = app - t * apq;
                work[q * n + q] = aqq + t * apq;
                work[p * n + q] = 0.0;
                work[q * n + p] = 0.0;

                for (0..n) |r| {
                    if (r != p and r != q) {
                        const arp = work[r * n + p];
                        const arq = work[r * n + q];
                        const nrp = c * arp - s * arq;
                        const nrq = s * arp + c * arq;
                        work[r * n + p] = nrp;
                        work[p * n + r] = nrp;
                        work[r * n + q] = nrq;
                        work[q * n + r] = nrq;
                    }
                    const vrp = evecs[r * n + p];
                    const vrq = evecs[r * n + q];
                    evecs[r * n + p] = c * vrp - s * vrq;
                    evecs[r * n + q] = s * vrp + c * vrq;
                }
            }
        }
        if (max_off <= 1.0e-14) break;
    }

    for (0..n) |i| {
        evals[i] = work[i * n + i];
    }

    // Sort eigenvalues ascending together with eigenvector columns
    for (0..n) |i| {
        var min_idx = i;
        var j: usize = i + 1;
        while (j < n) : (j += 1) {
            if (evals[j] < evals[min_idx]) min_idx = j;
        }
        if (min_idx != i) {
            const tmp_e = evals[i];
            evals[i] = evals[min_idx];
            evals[min_idx] = tmp_e;
            for (0..n) |r| {
                const tmp_v = evecs[r * n + i];
                evecs[r * n + i] = evecs[r * n + min_idx];
                evecs[r * n + min_idx] = tmp_v;
            }
        }
    }
}

/// Exact 4x4 matrix exponential exp(coeff * H) for real symmetric 4x4 bond Hamiltonian H
pub fn expm4x4(h_real: [16]f64, coeff: C64) [16]C64 {
    var evals: [4]f64 = undefined;
    var evecs: [16]f64 = undefined;
    var work: [16]f64 = undefined;
    eigRealSymmetric(&h_real, 4, &evals, &evecs, &work);

    var exp_lam: [4]C64 = undefined;
    for (0..4) |k| {
        exp_lam[k] = coeff.scale(evals[k]).exp();
    }

    var out: [16]C64 = undefined;
    for (0..4) |i| {
        for (0..4) |j| {
            var sum = C64.zero;
            for (0..4) |k| {
                const qik = evecs[i * 4 + k];
                const qjk = evecs[j * 4 + k];
                sum = sum.add(exp_lam[k].scale(qik * qjk));
            }
            out[i * 4 + j] = sum;
        }
    }
    return out;
}

/// Matrix-free Hermitian Lanczos ground-state eigensolver for DMRG effective Hamiltonian.
/// Calls `apply_fn(ctx, in_vec, out_vec)` to compute out = H_eff * in.
/// Returns ground-state eigenvalue E0 and writes normalized eigenvector into `state`.
pub fn lanczosGroundState(
    comptime Ctx: type,
    alloc: std.mem.Allocator,
    ctx: Ctx,
    apply_fn: *const fn (Ctx, []const C64, []C64) void,
    state: []C64,
    max_steps: usize,
) !f64 {
    const dim = state.len;
    const m = @min(max_steps, dim);

    const basis = try alloc.alloc(C64, m * dim);
    const w = try alloc.alloc(C64, dim);
    const alphas = try alloc.alloc(f64, m);
    const betas = try alloc.alloc(f64, m);
    @memset(alphas, 0.0);
    @memset(betas, 0.0);

    // Normalize initial Krylov vector q_0 = state / ||state||
    const n0 = std.math.sqrt(cs.norm2(state));
    const q0 = basis[0..dim];
    if (n0 > 1.0e-14) {
        for (0..dim) |i| {
            q0[i] = state[i].scale(1.0 / n0);
        }
    } else {
        @memset(q0, C64.zero);
        q0[0] = C64.one;
    }

    var actual_m: usize = 0;
    for (0..m) |j| {
        const qj = basis[j * dim .. (j + 1) * dim];
        apply_fn(ctx, qj, w);

        // alpha_j = Re(<q_j, w>)
        const alpha = cs.innerProduct(qj, w).re;
        alphas[j] = alpha;
        actual_m = j + 1;

        // w = w - alpha_j * q_j - beta_{j-1} * q_{j-1}
        cs.axpy(C64.fromReal(-alpha), qj, w);
        if (j > 0) {
            const q_prev = basis[(j - 1) * dim .. j * dim];
            cs.axpy(C64.fromReal(-betas[j - 1]), q_prev, w);
        }

        // Full reorthogonalization (prevents loss of orthogonality in Krylov space)
        for (0..j + 1) |k| {
            const qk = basis[k * dim .. (k + 1) * dim];
            const ov = cs.innerProduct(qk, w);
            cs.axpy(ov.neg(), qk, w);
        }

        const beta = std.math.sqrt(cs.norm2(w));
        betas[j] = beta;
        if (beta < 1.0e-12 or j + 1 >= m) break;

        const q_next = basis[(j + 1) * dim .. (j + 2) * dim];
        const inv_b = 1.0 / beta;
        for (0..dim) |i| {
            q_next[i] = w[i].scale(inv_b);
        }
    }

    // Diagonalize actual_m x actual_m real symmetric tridiagonal matrix T
    const tmat = try alloc.alloc(f64, actual_m * actual_m);
    const tvecs = try alloc.alloc(f64, actual_m * actual_m);
    const twork = try alloc.alloc(f64, actual_m * actual_m);
    const tevals = try alloc.alloc(f64, actual_m);
    @memset(tmat, 0.0);
    for (0..actual_m) |j| {
        tmat[j * actual_m + j] = alphas[j];
        if (j + 1 < actual_m) {
            tmat[j * actual_m + (j + 1)] = betas[j];
            tmat[(j + 1) * actual_m + j] = betas[j];
        }
    }
    eigRealSymmetric(tmat, actual_m, tevals, tvecs, twork);

    // Reconstruct ground-state eigenvector: state = sum_k tvecs[k, 0] * q_k
    @memset(state, C64.zero);
    for (0..actual_m) |k| {
        const coeff = tvecs[k * actual_m + 0];
        const qk = basis[k * dim .. (k + 1) * dim];
        cs.axpy(C64.fromReal(coeff), qk, state);
    }
    const final_n = std.math.sqrt(cs.norm2(state));
    if (final_n > 1.0e-15) {
        cs.scaleSlice(state, 1.0 / final_n);
    }
    return tevals[0];
}
