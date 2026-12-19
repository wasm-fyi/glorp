module iram;

import mem;
import sparse;
import hessenberg_qr;

const uint TARGET_LM = 0; // Largest Magnitude |lambda|
const uint TARGET_LR = 1; // Largest Real Part Re(lambda)

struct ArnoldiWorkspace {
    sparse::CsrMatrix mat;
    double[sparse::MAX_N * (hessenberg_qr::MAX_M + 1)] v_basis; // V[:, j] stored at v_basis[j * MAX_N + i]
    double[sparse::MAX_N * (hessenberg_qr::MAX_M + 1)] v_next;
    double[hessenberg_qr::MAX_M * hessenberg_qr::MAX_M] h_mat;
    double[hessenberg_qr::MAX_M * hessenberg_qr::MAX_M] q_acc;
    double[hessenberg_qr::MAX_M * hessenberg_qr::MAX_M] t_buf;
    double[hessenberg_qr::MAX_M * hessenberg_qr::MAX_M] z_buf;
    double[sparse::MAX_N] f_res;
    double[sparse::MAX_N] w_tmp;
    double[sparse::MAX_N] ax_r;
    double[sparse::MAX_N] ax_i;
    hessenberg_qr::EigenList eigs;
}

struct IramResult {
    uint restarts;
    uint converged;
    uint k_req;
    double max_eig_residual;
    double ortho_error;
    double[10] eig_re;
    double[10] eig_im;
    double[10] eig_res;
}

// Perform Arnoldi factorization steps from start_j .. m-1
// Assumes V[:, 0..start_j] is orthonormal and f_res is the unnormalized residual before step start_j (when start_j > 0)
fn double arnoldi_expand(ArnoldiWorkspace* ws, uint n, uint start_j, uint m, ulong* rng) {
    double beta = 0.0;
    if (start_j == 0) {
        // Initialize normalized starting vector V[:, 0]
        double nrm2 = 0.0;
        for (uint i = 0; i < n; i++) {
            double val = ((double)(mem::splitmix64(rng) % 2001) - 1000.0) * 0.001;
            ws.v_basis[i] = val;
            nrm2 += val * val;
        }
        double inv = 1.0 / mem::sqrt_d(nrm2);
        for (uint i = 0; i < n; i++) ws.v_basis[i] *= inv;
    } else {
        // f_res -> V[:, start_j], set H[start_j, start_j - 1] = ||f_res||
        beta = sparse::vec_norm2(n, &ws.f_res[0]);
        ws.h_mat[start_j * hessenberg_qr::MAX_M + (start_j - 1)] = beta;
        if (beta > 1e-15) {
            double inv = 1.0 / beta;
            for (uint i = 0; i < n; i++) {
                ws.v_basis[start_j * sparse::MAX_N + i] = ws.f_res[i] * inv;
            }
        }
    }

    for (uint j = start_j; j < m; j++) {
        // Clear column j of H
        for (uint r = 0; r < m; r++) {
            ws.h_mat[r * hessenberg_qr::MAX_M + j] = 0.0;
        }

        // w = A * V[:, j]
        sparse::csr_matvec(&ws.mat, &ws.v_basis[j * sparse::MAX_N], &ws.w_tmp[0]);
        double w_norm_orig = sparse::vec_norm2(n, &ws.w_tmp[0]);

        // Modified Gram-Schmidt orthogonalization against V[:, 0..j]
        for (uint i = 0; i <= j; i++) {
            double h_ij = sparse::vec_dot(n, &ws.v_basis[i * sparse::MAX_N], &ws.w_tmp[0]);
            ws.h_mat[i * hessenberg_qr::MAX_M + j] = h_ij;
            for (uint r = 0; r < n; r++) {
                ws.w_tmp[r] -= h_ij * ws.v_basis[i * sparse::MAX_N + r];
            }
        }

        // DGKS iterative reorthogonalization if cancellation occurred
        double w_norm = sparse::vec_norm2(n, &ws.w_tmp[0]);
        if (w_norm < 0.7071067811865476 * w_norm_orig) {
            for (uint i = 0; i <= j; i++) {
                double corr = sparse::vec_dot(n, &ws.v_basis[i * sparse::MAX_N], &ws.w_tmp[0]);
                ws.h_mat[i * hessenberg_qr::MAX_M + j] += corr;
                for (uint r = 0; r < n; r++) {
                    ws.w_tmp[r] -= corr * ws.v_basis[i * sparse::MAX_N + r];
                }
            }
            w_norm = sparse::vec_norm2(n, &ws.w_tmp[0]);
        }

        // Invariant subspace breakdown recovery with deterministic orthogonal restart vector
        if (w_norm < 1e-13 * (w_norm_orig + 1.0)) {
            for (uint r = 0; r < n; r++) {
                ws.w_tmp[r] = ((double)(mem::splitmix64(rng) % 2001) - 1000.0) * 0.001;
            }
            for (uint pass = 0; pass < 2; pass++) {
                for (uint i = 0; i <= j; i++) {
                    double d = sparse::vec_dot(n, &ws.v_basis[i * sparse::MAX_N], &ws.w_tmp[0]);
                    for (uint r = 0; r < n; r++) ws.w_tmp[r] -= d * ws.v_basis[i * sparse::MAX_N + r];
                }
            }
            w_norm = sparse::vec_norm2(n, &ws.w_tmp[0]);
            beta = 0.0;
        } else {
            beta = w_norm;
        }

        if (j + 1 < m) {
            ws.h_mat[(j + 1) * hessenberg_qr::MAX_M + j] = beta;
            double inv = w_norm > 0.0 ? (1.0 / w_norm) : 0.0;
            for (uint r = 0; r < n; r++) {
                ws.v_basis[(j + 1) * sparse::MAX_N + r] = ws.w_tmp[r] * inv;
            }
        } else {
            // Save f_res = w_tmp for step m-1
            for (uint r = 0; r < n; r++) {
                ws.f_res[r] = ws.w_tmp[r];
            }
        }
    }

    return beta;
}

fn double ritz_score(hessenberg_qr::EigenList* eigs, uint idx, uint target_mode) {
    if (target_mode == TARGET_LR) {
        return eigs.re[idx];
    }
    return mem::hypot_d(eigs.re[idx], eigs.im[idx]);
}

// Sort indices 0..m-1 descending by target criterion while keeping conjugate pairs adjacent
fn void sort_ritz_indices(hessenberg_qr::EigenList* eigs, uint m, uint target_mode, uint* order) {
    for (uint i = 0; i < m; i++) order[i] = i;
    for (uint i = 0; i < m; i++) {
        uint best = i;
        double best_s = ritz_score(eigs, order[i], target_mode);
        for (uint j = i + 1; j < m; j++) {
            double sj = ritz_score(eigs, order[j], target_mode);
            if (sj > best_s) {
                best_s = sj;
                best = j;
            }
        }
        uint tmp = order[i];
        order[i] = order[best];
        order[best] = tmp;
    }
}

fn void run_iram(ArnoldiWorkspace* ws, uint k_req, uint m, uint target_mode, uint max_restarts, double tol, ulong seed, IramResult* res) {
    uint n = ws.mat.n;
    ulong rng = seed;
    res.k_req = k_req;
    res.restarts = 0;
    res.converged = 0;

    for (uint i = 0; i < hessenberg_qr::MAX_M * hessenberg_qr::MAX_M; i++) {
        ws.h_mat[i] = 0.0;
    }

    double beta_m = arnoldi_expand(ws, n, 0, m, &rng);
    uint[hessenberg_qr::MAX_M] order;

    for (uint restart = 0; restart < max_restarts; restart++) {
        hessenberg_qr::compute_ritz_pairs(&ws.h_mat[0], m, &ws.t_buf[0], &ws.z_buf[0], &ws.eigs);
        sort_ritz_indices(&ws.eigs, m, target_mode, &order[0]);

        // Ensure complex conjugate pair is not split across k_eff
        uint k_eff = k_req;
        if (k_eff < m && ws.eigs.im[order[k_eff - 1]] != 0.0) {
            // Check if partner order[k_eff] has opposite imaginary part
            uint idx_last = order[k_eff - 1];
            uint idx_next = order[k_eff];
            if (mem::fabs_d(ws.eigs.re[idx_last] - ws.eigs.re[idx_next]) < 1e-10 &&
                mem::fabs_d(ws.eigs.im[idx_last] + ws.eigs.im[idx_next]) < 1e-10) {
                k_eff++;
            }
        }

        // Check convergence of top k_req Ritz pairs via Arnoldi bound
        uint conv = 0;
        for (uint i = 0; i < k_req; i++) {
            uint ei = order[i];
            double y_bot = mem::hypot_d(ws.eigs.y_re[ei], ws.eigs.y_im[ei]);
            double lam_mag = mem::hypot_d(ws.eigs.re[ei], ws.eigs.im[ei]);
            double bnd = beta_m * y_bot;
            if (bnd <= tol * mem::fmax_d(1.0, lam_mag)) {
                conv++;
            }
        }
        res.converged = conv;
        res.restarts = restart;
        if (conv >= k_req || beta_m < 1e-14) {
            break;
        }

        // Initialize Q_acc = I_m
        for (uint r = 0; r < m; r++) {
            for (uint c = 0; c < m; c++) {
                ws.q_acc[r * hessenberg_qr::MAX_M + c] = (r == c) ? 1.0 : 0.0;
            }
        }

        // Apply p = m - k_eff unwanted shifts (implicit polynomial restart)
        uint s_idx = k_eff;
        while (s_idx < m) {
            uint ei = order[s_idx];
            if (s_idx + 1 < m && mem::fabs_d(ws.eigs.im[ei]) > 1e-12) {
                double s_tr = 2.0 * ws.eigs.re[ei];
                double d_det = ws.eigs.re[ei] * ws.eigs.re[ei] + ws.eigs.im[ei] * ws.eigs.im[ei];
                hessenberg_qr::apply_double_shift_step(&ws.h_mat[0], &ws.q_acc[0], m, 0, m - 1, s_tr, d_det);
                s_idx += 2;
            } else {
                hessenberg_qr::apply_real_shift(&ws.h_mat[0], &ws.q_acc[0], m, ws.eigs.re[ei]);
                s_idx += 1;
            }
        }

        // Update Krylov basis V_next[:, 0..k_eff-1] = V[:, 0..m-1] * Q_acc[:, 0..k_eff-1]
        for (uint col = 0; col < k_eff; col++) {
            for (uint r = 0; r < n; r++) {
                double acc = 0.0;
                for (uint j = 0; j < m; j++) {
                    acc += ws.v_basis[j * sparse::MAX_N + r] * ws.q_acc[j * hessenberg_qr::MAX_M + col];
                }
                ws.v_next[col * sparse::MAX_N + r] = acc;
            }
        }
        // Update residual vector f_res = V[:, k_eff]*H[k_eff, k_eff-1] + f_res * Q_acc[m-1, k_eff-1]
        double h_sub = ws.h_mat[k_eff * hessenberg_qr::MAX_M + (k_eff - 1)];
        double q_bot = ws.q_acc[(m - 1) * hessenberg_qr::MAX_M + (k_eff - 1)];
        for (uint r = 0; r < n; r++) {
            double v_k = 0.0;
            for (uint j = 0; j < m; j++) {
                v_k += ws.v_basis[j * sparse::MAX_N + r] * ws.q_acc[j * hessenberg_qr::MAX_M + k_eff];
            }
            ws.f_res[r] = h_sub * v_k + q_bot * ws.f_res[r];
        }

        for (uint col = 0; col < k_eff; col++) {
            for (uint r = 0; r < n; r++) {
                ws.v_basis[col * sparse::MAX_N + r] = ws.v_next[col * sparse::MAX_N + r];
            }
        }

        // Re-orthogonalize V_basis[:, 0..k_eff-1] against minor rounding drift
        for (uint col = 0; col < k_eff; col++) {
            for (uint prev = 0; prev < col; prev++) {
                double d = sparse::vec_dot(n, &ws.v_basis[prev * sparse::MAX_N], &ws.v_basis[col * sparse::MAX_N]);
                for (uint r = 0; r < n; r++) {
                    ws.v_basis[col * sparse::MAX_N + r] -= d * ws.v_basis[prev * sparse::MAX_N + r];
                }
            }
            double nrm = sparse::vec_norm2(n, &ws.v_basis[col * sparse::MAX_N]);
            if (nrm > 0.0) {
                double inv = 1.0 / nrm;
                for (uint r = 0; r < n; r++) ws.v_basis[col * sparse::MAX_N + r] *= inv;
            }
        }

        beta_m = arnoldi_expand(ws, n, k_eff, m, &rng);
    }

    // Final Ritz extraction & explicit eigenpair residual verification ||A x - lam x||_2
    hessenberg_qr::compute_ritz_pairs(&ws.h_mat[0], m, &ws.t_buf[0], &ws.z_buf[0], &ws.eigs);
    sort_ritz_indices(&ws.eigs, m, target_mode, &order[0]);

    // Measure Krylov basis orthogonality ||V_k^T V_k - I_k||_F
    double ortho_err2 = 0.0;
    for (uint i = 0; i < k_req; i++) {
        for (uint j = 0; j < k_req; j++) {
            double dot = sparse::vec_dot(n, &ws.v_basis[i * sparse::MAX_N], &ws.v_basis[j * sparse::MAX_N]);
            double target = (i == j) ? 1.0 : 0.0;
            double diff = dot - target;
            ortho_err2 += diff * diff;
        }
    }
    res.ortho_error = mem::sqrt_d(ortho_err2);
    res.max_eig_residual = 0.0;

    for (uint i = 0; i < k_req; i++) {
        uint ei = order[i];
        double lr = ws.eigs.re[ei];
        double li = ws.eigs.im[ei];
        res.eig_re[i] = lr;
        res.eig_im[i] = li;

        // Lift Ritz eigenvector x = V * y (real and imag parts)
        for (uint r = 0; r < n; r++) {
            double xr = 0.0;
            double xi = 0.0;
            for (uint j = 0; j < m; j++) {
                double vj = ws.v_basis[j * sparse::MAX_N + r];
                xr += vj * ws.eigs.vr[ei * hessenberg_qr::MAX_M + j];
                xi += vj * ws.eigs.vi[ei * hessenberg_qr::MAX_M + j];
            }
            ws.v_next[r] = xr;
            ws.w_tmp[r] = xi;
        }

        // Compute A * x_re and A * x_im
        sparse::csr_matvec(&ws.mat, &ws.v_next[0], &ws.ax_r[0]);
        sparse::csr_matvec(&ws.mat, &ws.w_tmp[0], &ws.ax_i[0]);

        double res2 = 0.0;
        double x2 = 0.0;
        for (uint r = 0; r < n; r++) {
            double xr = ws.v_next[r];
            double xi = ws.w_tmp[r];
            double dr = ws.ax_r[r] - (lr * xr - li * xi);
            double di = ws.ax_i[r] - (lr * xi + li * xr);
            res2 += dr * dr + di * di;
            x2 += xr * xr + xi * xi;
        }
        double rel_res = mem::sqrt_d(res2) / mem::fmax_d(1.0, mem::sqrt_d(x2) * mem::hypot_d(lr, li));
        res.eig_res[i] = rel_res;
        if (rel_res > res.max_eig_residual) {
            res.max_eig_residual = rel_res;
        }
    }
}
