#include "rod.hpp"

static inline double &band_at(RodState *rod, int r, int c) {
    // Symmetric upper band: r <= c <= r + bw, stored at [(c - r) * n_dof + r]
    return rod->hess_band[(c - r) * rod->n_dof + r];
}

// Assemble banded tangent stiffness matrix via colored finite differences on analytical gradient
// Exploits exact locality of rod stencil (each DOF depends only on neighbor vertices/edges within bw)
static void assemble_banded_hessian(RodState *rod, double dt, const double *base_grad) {
    int n_dof = rod->n_dof;
    int bw = rod->bw;
    int n_v = rod->n_verts;
    double *H = rod->hess_band;
    for (int i = 0; i < (bw + 1) * n_dof; i++) H[i] = 0.0;

    double *g_pert = rod->cand_pos_buf;
    const double eps = 1e-6;

    // Color columns by stride (bw + 1) so perturbations in a single color don't overlap within bandwidth!
    // Wait: self-contact can couple distant nodes, so we perturb per local DOF or use local stencil.
    // For n_dof <= 260, perturbing by vertex/edge blocks or banded columns is fast & exact on the banded part.
    for (int c = 0; c < n_dof; c++) {
        double orig;
        bool is_pinned = false;
        if (c < 3 * n_v) {
            int vi = c / 3;
            int comp = c % 3;
            if (rod->pinned[vi]) is_pinned = true;
            double *p = (comp == 0) ? &rod->pos[vi].x : (comp == 1 ? &rod->pos[vi].y : &rod->pos[vi].z);
            orig = *p;
            if (!is_pinned) *p = orig + eps;
            rod_compute_energy_and_grad(rod, dt, true, g_pert);
            *p = orig;
        } else {
            int ei = c - 3 * n_v;
            if (rod->pin_theta[ei]) is_pinned = true;
            orig = rod->theta[ei];
            if (!is_pinned) rod->theta[ei] = orig + eps;
            rod_compute_energy_and_grad(rod, dt, true, g_pert);
            rod->theta[ei] = orig;
        }

        if (is_pinned) {
            band_at(rod, c, c) = 1.0;
            continue;
        }

        int r_start = (c - bw > 0) ? (c - bw) : 0;
        for (int r = r_start; r <= c; r++) {
            double deriv = (g_pert[r] - base_grad[r]) / eps;
            band_at(rod, r, c) = deriv;
        }
        // Symmetrize & add Tikhonov diagonal regularization for indefinite buckling regions
        if (band_at(rod, c, c) < 1e-4) {
            band_at(rod, c, c) = 1e-4;
        }
    }
}

// Banded Cholesky LDLT factorization + solve (H * x = -g) with adaptive SPD shift
static bool solve_banded_system(RodState *rod, const double *rhs, double *x) {
    int n = rod->n_dof;
    int bw = rod->bw;
    double shift = 1e-6;

    for (int attempt = 0; attempt < 6; attempt++) {
        // Copy upper band into working region? We solve in-place or backup diagonal
        bool ok = true;
        // Simple banded LDL^T in-place on L stored in upper band? Better: allocate small diag + backup
        double *diag = rod->cand_pos_buf; // reuse cand_pos_buf[0..n-1]
        for (int i = 0; i < n; i++) {
            diag[i] = band_at(rod, i, i);
            band_at(rod, i, i) += shift;
        }

        // Banded Cholesky L^T D L? Standard Cholesky L stored in upper band U (H = U^T U)
        for (int i = 0; i < n; i++) {
            double sum = band_at(rod, i, i);
            int k_start = (i - bw > 0) ? (i - bw) : 0;
            for (int k = k_start; k < i; k++) {
                double v = band_at(rod, k, i);
                sum -= v * v;
            }
            if (sum <= 1e-12) {
                ok = false;
                break;
            }
            double u_ii = sqrt(sum);
            band_at(rod, i, i) = u_ii;
            double inv_u = 1.0 / u_ii;
            int j_end = (i + bw < n - 1) ? (i + bw) : (n - 1);
            for (int j = i + 1; j <= j_end; j++) {
                double s = band_at(rod, i, j);
                int ks = (j - bw > 0) ? (j - bw) : 0;
                if (ks < k_start) ks = k_start;
                for (int k = ks; k < i; k++) {
                    s -= band_at(rod, k, i) * band_at(rod, k, j);
                }
                band_at(rod, i, j) = s * inv_u;
            }
        }

        if (ok) {
            // Forward solve U^T y = rhs
            for (int i = 0; i < n; i++) {
                double s = rhs[i];
                int k_start = (i - bw > 0) ? (i - bw) : 0;
                for (int k = k_start; k < i; k++) {
                    s -= band_at(rod, k, i) * x[k];
                }
                x[i] = s / band_at(rod, i, i);
            }
            // Backward solve U x = y
            for (int i = n - 1; i >= 0; i--) {
                double s = x[i];
                int j_end = (i + bw < n - 1) ? (i + bw) : (n - 1);
                for (int j = i + 1; j <= j_end; j++) {
                    s -= band_at(rod, i, j) * x[j];
                }
                x[i] = s / band_at(rod, i, i);
            }
            return true;
        }

        // Restore diagonal before retrying with larger shift
        for (int i = 0; i < n; i++) band_at(rod, i, i) = diag[i];
        shift *= 100.0;
    }
    return false;
}

int rod_newton_step(RodState *rod, double dt, int max_iters, double tol) {
    int n_v = rod->n_verts;
    int n_e = rod->n_edges;
    int n_dof = rod->n_dof;

    for (int i = 0; i < n_v; i++) {
        rod->prev_pos[i] = rod->pos[i];
        if (rod->pinned[i]) {
            rod->pos[i] = rod->pin_pos[i];
            rod->vel[i] = v3(0.0, 0.0, 0.0);
        }
    }
    for (int i = 0; i < n_e; i++) {
        if (rod->pin_theta[i]) rod->theta[i] = rod->pin_theta_v[i];
    }

    int iters = 0;
    for (int it = 0; it < max_iters; it++) {
        iters++;
        rod_update_bishop_frames(rod);
        double e0 = rod_compute_energy_and_grad(rod, dt, true, rod->grad);
        double gnorm2 = simd_dot_f64(rod->grad, rod->grad, n_dof);
        if (gnorm2 < tol * tol) break;

        assemble_banded_hessian(rod, dt, rod->grad);
        for (int i = 0; i < n_dof; i++) rod->step[i] = -rod->grad[i];

        if (!solve_banded_system(rod, rod->step, rod->step)) {
            // Steepest descent fallback
            for (int i = 0; i < n_dof; i++) rod->step[i] = -0.01 * rod->grad[i];
        }

        double slope = simd_dot_f64(rod->grad, rod->step, n_dof);
        if (slope >= 0.0) {
            for (int i = 0; i < n_dof; i++) rod->step[i] = -rod->grad[i];
            slope = -gnorm2;
        }

        // Save current DOFs
        Vec3 *saved_pos = (Vec3 *)glorp_malloc(sizeof(Vec3) * n_v);
        double *saved_th = (double *)glorp_malloc(sizeof(double) * n_e);
        for (int i = 0; i < n_v; i++) saved_pos[i] = rod->pos[i];
        for (int i = 0; i < n_e; i++) saved_th[i] = rod->theta[i];

        double alpha = 1.0;
        bool accepted = false;
        for (int ls = 0; ls < 10; ls++) {
            for (int i = 0; i < n_v; i++) {
                if (!rod->pinned[i]) {
                    rod->pos[i].x = saved_pos[i].x + alpha * rod->step[3 * i + 0];
                    rod->pos[i].y = saved_pos[i].y + alpha * rod->step[3 * i + 1];
                    rod->pos[i].z = saved_pos[i].z + alpha * rod->step[3 * i + 2];
                }
            }
            for (int i = 0; i < n_e; i++) {
                if (!rod->pin_theta[i]) {
                    rod->theta[i] = saved_th[i] + alpha * rod->step[3 * n_v + i];
                }
            }
            double e1 = rod_compute_energy_and_grad(rod, dt, true, rod->cand_pos_buf);
            if (e1 <= e0 + 1e-4 * alpha * slope) {
                accepted = true;
                break;
            }
            alpha *= 0.5;
        }
        if (!accepted) {
            for (int i = 0; i < n_v; i++) rod->pos[i] = saved_pos[i];
            for (int i = 0; i < n_e; i++) rod->theta[i] = saved_th[i];
        }
        glorp_free(saved_th);
        glorp_free(saved_pos);
        if (!accepted) break;
    }

    if (dt > 0.0) {
        double inv_dt = 1.0 / dt;
        for (int i = 0; i < n_v; i++) {
            if (!rod->pinned[i]) {
                rod->vel[i] = v_scale(v_sub(rod->pos[i], rod->prev_pos[i]), inv_dt);
            }
        }
    }
    rod_update_bishop_frames(rod);
    return iters;
}
