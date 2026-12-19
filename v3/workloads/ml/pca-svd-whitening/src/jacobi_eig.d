module jacobi_eig;

import types;

/// Symmetric cyclic Jacobi eigensolver: C = V * diag(eigvals) * V^T
/// Sorts eigenpairs in descending eigenvalue order and enforces canonical signs.
void symmetricJacobiEigen(
    double* mat,
    double* eigvecs,
    double* eigvals,
    size_t dim,
    size_t max_sweeps
) {
    // Initialize V = I
    for (size_t i = 0; i < dim; i++) {
        for (size_t j = 0; j < dim; j++) {
            eigvecs[i * dim + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    for (size_t sweep = 0; sweep < max_sweeps; sweep++) {
        double off_norm_sq = 0.0;
        for (size_t p = 0; p < dim; p++) {
            for (size_t q = p + 1; q < dim; q++) {
                double a_pq = mat[p * dim + q];
                off_norm_sq += a_pq * a_pq;
                if (rt_fabs(a_pq) < 1e-13) continue;

                double a_pp = mat[p * dim + p];
                double a_qq = mat[q * dim + q];
                double tau = (a_qq - a_pp) / (2.0 * a_pq);
                double t;
                if (tau >= 0.0) {
                    t = 1.0 / (tau + rt_sqrt(1.0 + tau * tau));
                } else {
                    t = -1.0 / (-tau + rt_sqrt(1.0 + tau * tau));
                }
                double c = 1.0 / rt_sqrt(1.0 + t * t);
                double s = t * c;

                // Update diagonal and (p, q)
                mat[p * dim + p] = a_pp - t * a_pq;
                mat[q * dim + q] = a_qq + t * a_pq;
                mat[p * dim + q] = 0.0;
                mat[q * dim + p] = 0.0;

                // Update remaining entries in rows/cols p and q
                for (size_t r = 0; r < dim; r++) {
                    if (r == p || r == q) continue;
                    double arp = mat[r * dim + p];
                    double arq = mat[r * dim + q];
                    double nrp = c * arp - s * arq;
                    double nrq = s * arp + c * arq;
                    mat[r * dim + p] = nrp;
                    mat[p * dim + r] = nrp;
                    mat[r * dim + q] = nrq;
                    mat[q * dim + r] = nrq;
                }

                rt_jacobi_rotate_cols(eigvecs, dim, p, q, c, s);
            }
        }
        if (off_norm_sq < 1e-22) break;
    }

    for (size_t i = 0; i < dim; i++) {
        eigvals[i] = mat[i * dim + i];
    }

    // Selection sort eigenvalues descending and swap eigenvector columns
    for (size_t i = 0; i + 1 < dim; i++) {
        size_t best = i;
        for (size_t j = i + 1; j < dim; j++) {
            if (eigvals[j] > eigvals[best]) best = j;
        }
        if (best != i) {
            double tmp_v = eigvals[i];
            eigvals[i] = eigvals[best];
            eigvals[best] = tmp_v;
            for (size_t r = 0; r < dim; r++) {
                double tv = eigvecs[r * dim + i];
                eigvecs[r * dim + i] = eigvecs[r * dim + best];
                eigvecs[r * dim + best] = tv;
            }
        }
    }

    // Canonical sign convention on each eigenvector column
    for (size_t k = 0; k < dim; k++) {
        size_t max_r = 0;
        double max_abs = 0.0;
        for (size_t r = 0; r < dim; r++) {
            double av = rt_fabs(eigvecs[r * dim + k]);
            if (av > max_abs) {
                max_abs = av;
                max_r = r;
            }
        }
        if (eigvecs[max_r * dim + k] < 0.0) {
            for (size_t r = 0; r < dim; r++) {
                eigvecs[r * dim + k] = -eigvecs[r * dim + k];
            }
        }
    }
}
