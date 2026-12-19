module subspace;

import types;
import jacobi_eig;

/* Build a symmetric positive-definite test matrix A = Q_basis * diag(spectrum) * Q_basis^T
   with prescribed clustered eigenvalues at the top of the spectrum. */
double* buildClusteredSymMatrix(int n, int clustered_mode, ulong seed) {
    double* A = cast(double*)glorp_calloc(cast(size_t)(n * n), double.sizeof);
    double* B = cast(double*)glorp_malloc(cast(size_t)(n * n) * double.sizeof);
    double* spec = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);

    /* Orthogonal DCT-like matrix rotated by Householder reflections */
    double pi_n = 3.14159265358979323846 / cast(double)n;
    for (int i = 0; i < n; i++) {
        double s = (i == 0) ? sqrt(1.0 / cast(double)n) : sqrt(2.0 / cast(double)n);
        for (int j = 0; j < n; j++) {
            B[cast(size_t)j * n + i] = s * cos(pi_n * (cast(double)i + 0.5) * cast(double)j);
        }
    }

    if (clustered_mode) {
        spec[0] = 28.00;
        spec[1] = 27.94;
        spec[2] = 27.87;
        spec[3] = 27.79;
        spec[4] = 19.50;
        spec[5] = 19.42;
        for (int i = 6; i < n; i++) {
            spec[i] = 10.0 / (1.0 + 0.35 * cast(double)(i - 5));
        }
    } else {
        for (int i = 0; i < n; i++) {
            spec[i] = 32.0 * (1.0 / (1.0 + 0.14 * cast(double)i)) + 0.05 * sin(cast(double)i);
        }
    }

    /* Apply two deterministic Householder mixes on columns of B */
    ulong rng = seed;
    double* v = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    for (int h = 0; h < 2; h++) {
        double n2 = 0.0;
        for (int i = 0; i < n; i++) {
            v[i] = (cast(double)(cast(long)(splitmix64(rng) >> 12)) / cast(double)(1UL << 51)) - 1.0;
            n2 += v[i] * v[i];
        }
        double inv_n2 = 2.0 / n2;
        for (int col = 0; col < n; col++) {
            double* bc = B + cast(size_t)col * n;
            double dot = 0.0;
            for (int i = 0; i < n; i++) dot += v[i] * bc[i];
            double sc = inv_n2 * dot;
            for (int i = 0; i < n; i++) bc[i] -= sc * v[i];
        }
    }
    glorp_free(v);

    /* A = sum_k spec[k] * b_k * b_k^T */
    for (int k = 0; k < n; k++) {
        double sk = spec[k];
        const double* bk = B + cast(size_t)k * n;
        for (int i = 0; i < n; i++) {
            double sb = sk * bk[i];
            double* ai = A + cast(size_t)i * n;
            for (int j = 0; j < n; j++) {
                ai[j] += sb * bk[j];
            }
        }
    }

    glorp_free(spec);
    glorp_free(B);
    return A;
}

private void matMulBlock(int n, int m, const double* A, const double* Q, double* Z) {
    for (int j = 0; j < m; j++) {
        const double* qj = Q + cast(size_t)j * n;
        double* zj = Z + cast(size_t)j * n;
        for (int i = 0; i < n; i++) {
            const double* ai = A + cast(size_t)i * n;
            double acc = 0.0;
            for (int k = 0; k < n; k++) acc += ai[k] * qj[k];
            zj[i] = acc;
        }
    }
}

private void rotateBlock(int n, int m, const double* Q, const double* V, double* Q_out) {
    for (int j = 0; j < m; j++) {
        double* dst = Q_out + cast(size_t)j * n;
        for (int i = 0; i < n; i++) dst[i] = 0.0;
        for (int k = 0; k < m; k++) {
            double vkj = V[cast(size_t)k * m + j];
            const double* qk = Q + cast(size_t)k * n;
            for (int i = 0; i < n; i++) dst[i] += vkj * qk[i];
        }
    }
}

SubspaceResult runSubspaceIteration(int n, int m, int k_target, int max_iters, double tol,
                                    const double* A, ulong seed) {
    double* Q = cast(double*)glorp_malloc(cast(size_t)(n * m) * double.sizeof);
    double* Z = cast(double*)glorp_malloc(cast(size_t)(n * m) * double.sizeof);
    double* AQ = cast(double*)glorp_malloc(cast(size_t)(n * m) * double.sizeof);
    double* H = cast(double*)glorp_malloc(cast(size_t)(m * m) * double.sizeof);
    double* V = cast(double*)glorp_malloc(cast(size_t)(m * m) * double.sizeof);
    double* evals = cast(double*)glorp_malloc(cast(size_t)m * double.sizeof);

    ulong rng = seed;
    for (int j = 0; j < m; j++) {
        double* qj = Q + cast(size_t)j * n;
        for (int i = 0; i < n; i++) {
            qj[i] = (cast(double)(cast(long)(splitmix64(rng) >> 12)) / cast(double)(1UL << 51)) - 1.0;
        }
    }
    orthonormalizeBlock(n, m, Q);

    int iters = 0;
    double max_res = 1.0;

    for (int it = 0; it < max_iters; it++) {
        iters = it + 1;

        /* 2 power steps per Rayleigh-Ritz projection for fast subspace separation */
        matMulBlock(n, m, A, Q, Z);
        orthonormalizeBlock(n, m, Z);
        matMulBlock(n, m, A, Z, Q);
        orthonormalizeBlock(n, m, Q);

        /* Rayleigh-Ritz projection: AQ = A * Q, H = Q^T * AQ */
        matMulBlock(n, m, A, Q, AQ);
        for (int i = 0; i < m; i++) {
            const double* qi = Q + cast(size_t)i * n;
            for (int j = i; j < m; j++) {
                const double* aqj = AQ + cast(size_t)j * n;
                double dot = 0.0;
                for (int r = 0; r < n; r++) dot += qi[r] * aqj[r];
                H[cast(size_t)i * m + j] = dot;
                H[cast(size_t)j * m + i] = dot;
            }
        }

        jacobiSymmetricEig(m, H, V, evals);

        /* Rotate Q <- Q * V and AQ <- AQ * V to check Ritz residuals directly */
        rotateBlock(n, m, Q, V, Z);
        for (size_t idx = 0; idx < cast(size_t)(n * m); idx++) Q[idx] = Z[idx];
        rotateBlock(n, m, AQ, V, Z);
        for (size_t idx = 0; idx < cast(size_t)(n * m); idx++) AQ[idx] = Z[idx];

        max_res = 0.0;
        for (int j = 0; j < k_target; j++) {
            const double* qj = Q + cast(size_t)j * n;
            const double* aqj = AQ + cast(size_t)j * n;
            double lam = evals[j];
            double err2 = 0.0;
            for (int i = 0; i < n; i++) {
                double d = aqj[i] - lam * qj[i];
                err2 += d * d;
            }
            double rel = sqrt(err2) / (fabs(lam) + 1e-30);
            if (rel > max_res) max_res = rel;
        }
        if (max_res < tol) break;
    }

    /* Canonicalize eigenvector column signs */
    for (int j = 0; j < m; j++) {
        double* qj = Q + cast(size_t)j * n;
        int best_i = 0;
        double best_v = 0.0;
        for (int i = 0; i < n; i++) {
            double av = fabs(qj[i]);
            if (av > best_v) { best_v = av; best_i = i; }
        }
        if (qj[best_i] < 0.0) {
            for (int i = 0; i < n; i++) qj[i] = -qj[i];
        }
    }

    /* Orthogonality check ||Q^T Q - I_m||_F */
    double ortho2 = 0.0;
    for (int i = 0; i < m; i++) {
        const double* qi = Q + cast(size_t)i * n;
        for (int j = 0; j < m; j++) {
            const double* qj = Q + cast(size_t)j * n;
            double dot = 0.0;
            for (int r = 0; r < n; r++) dot += qi[r] * qj[r];
            double target = (i == j) ? 1.0 : 0.0;
            double d = dot - target;
            ortho2 += d * d;
        }
    }

    glorp_free(V);
    glorp_free(H);
    glorp_free(AQ);
    glorp_free(Z);

    SubspaceResult res;
    res.n = n;
    res.m = m;
    res.iters = iters;
    res.evals = evals;
    res.Q = Q;
    res.max_res_err = max_res;
    res.ortho_err = sqrt(ortho2);
    return res;
}
