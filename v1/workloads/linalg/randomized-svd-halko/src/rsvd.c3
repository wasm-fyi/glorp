module rsvd;

import mem;
import math_rng;
import linalg;

struct RsvdResult {
    double rel_frob_err;
    double ortho_err;
    double tail_energy_ratio;
    int jacobi_sweeps;
}

// Halko-Martinsson-Tropp (2011) Randomized SVD with Subspace Power Iterations (Algorithm 4.4 + 5.1).
// A is m x n; target rank k, oversampling p (l = k + p <= n), power iterations q_iters.
fn RsvdResult randomized_svd(
    double* a,
    usz m,
    usz n,
    usz k,
    usz p,
    int q_iters,
    ulong* rng,
    double* u_out, // m x k
    double* s_out, // k
    double* v_out  // n x k
) {
    usz l = k + p;
    usz mark = mem::arena_mark();

    double* omega = mem::alloc_doubles(n * l);
    double* q_mat = mem::alloc_doubles(m * l);
    double* z_mat = mem::alloc_doubles(n * l);
    double* b_mat = mem::alloc_doubles(l * n);
    double* u_tilde = mem::alloc_doubles(l * l);
    double* s_full = mem::alloc_doubles(l);
    double* v_full = mem::alloc_doubles(n * l);
    double* u_full = mem::alloc_doubles(m * l);

    // 1. Gaussian random test matrix Omega (n x l)
    for (usz i = 0; i < n * l; i++) {
        omega[i] = math_rng::rand_normal(rng);
    }

    // 2. Initial range sketch Y = A * Omega, orthonormalize Q = qr(Y)
    linalg::matmul(a, omega, q_mat, m, n, l);
    linalg::qr_orthonormalize(q_mat, m, l);

    // 3. Subspace power iterations: Q <- qr(A * qr(A^T * Q))
    for (int it = 0; it < q_iters; it++) {
        linalg::matmul_tn(a, q_mat, z_mat, m, n, l);
        linalg::qr_orthonormalize(z_mat, n, l);
        linalg::matmul(a, z_mat, q_mat, m, n, l);
        linalg::qr_orthonormalize(q_mat, m, l);
    }

    // 4. Project B = Q^T * A (l x n)
    linalg::matmul_tn(q_mat, a, b_mat, m, l, n);

    // 5. Small exact SVD: B = U_tilde * diag(S_full) * V_full^T
    int sweeps = linalg::jacobi_svd_wide(b_mat, l, n, u_tilde, s_full, v_full);

    // 6. Lift U_full = Q * U_tilde (m x l) and truncate to top k
    linalg::matmul(q_mat, u_tilde, u_full, m, l, l);
    for (usz j = 0; j < k; j++) {
        s_out[j] = s_full[j];
        for (usz i = 0; i < m; i++) u_out[i * k + j] = u_full[i * l + j];
        for (usz i = 0; i < n; i++) v_out[i * k + j] = v_full[i * l + j];
    }

    // 7. Compute ||A - U_k * diag(S_k) * V_k^T||_F / ||A||_F and ||I_k - U_k^T U_k||_F
    double err2 = 0.0;
    double ref2 = 0.0;
    for (usz i = 0; i < m; i++) {
        for (usz j = 0; j < n; j++) {
            double approx = 0.0;
            for (usz r = 0; r < k; r++) {
                approx += u_out[i * k + r] * s_out[r] * v_out[j * k + r];
            }
            double av = a[i * n + j];
            double d = av - approx;
            err2 += d * d;
            ref2 += av * av;
        }
    }

    double orth2 = 0.0;
    for (usz a_col = 0; a_col < k; a_col++) {
        for (usz b_col = 0; b_col < k; b_col++) {
            double dot = 0.0;
            for (usz i = 0; i < m; i++) {
                dot += u_out[i * k + a_col] * u_out[i * k + b_col];
            }
            double d = dot - (a_col == b_col ? 1.0 : 0.0);
            orth2 += d * d;
        }
    }

    double top_e = 0.0;
    for (usz r = 0; r < k; r++) top_e += s_out[r] * s_out[r];

    mem::arena_restore(mark);

    RsvdResult res;
    res.rel_frob_err = ref2 > 0.0 ? math_rng::sqrt_d(err2 / ref2) : 0.0;
    res.ortho_err = math_rng::sqrt_d(orth2);
    res.tail_energy_ratio = ref2 > 0.0 ? top_e / ref2 : 1.0;
    res.jacobi_sweeps = sweeps;
    return res;
}
