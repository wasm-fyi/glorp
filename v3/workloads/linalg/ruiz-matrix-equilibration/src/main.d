module main;

extern (C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);

    double sqrt(double x);
    double fabs(double x);
    double sin(double x);
    double cos(double x);
    double pow(double x, double y);

    ulong XXH64(const void* input, size_t length, ulong seed);

    void ruiz_aux_reset();
    void ruiz_aux_save_scales(const void* src, ulong aux_off, ulong nbytes);
    void ruiz_aux_load_scales(ulong aux_off, void* dst, ulong nbytes);
    double ruiz_aux_log_sum(ulong aux_off, ulong count);
}

private ulong splitmix64(ref ulong state) {
    ulong z = (state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private long quantize64(double v, double scale) {
    double x = v * scale;
    if (x >= 2.0e9) return 2000000000L;
    if (x <= -2.0e9) return -2000000000L;
    return cast(long)x;
}

struct SparseCsr {
    int n;
    int nnz;
    int* row_ptr;
    int* col_idx;
    double* vals;
}

private SparseCsr buildBadlyScaledSymmetricCsr(int n) {
    SparseCsr A;
    A.n = n;
    int max_nnz = n * 5;
    A.row_ptr = cast(int*)glorp_malloc(cast(size_t)(n + 1) * int.sizeof);
    A.col_idx = cast(int*)glorp_malloc(cast(size_t)max_nnz * int.sizeof);
    A.vals    = cast(double*)glorp_malloc(cast(size_t)max_nnz * double.sizeof);

    /* Deliberate 12-order-of-magnitude diagonal scaling across rows/columns */
    double* row_scale = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    for (int i = 0; i < n; i++) {
        double exp_val = -5.0 + 10.0 * (cast(double)i / cast(double)(n - 1));
        row_scale[i] = pow(10.0, exp_val * 0.5);
    }

    int pos = 0;
    A.row_ptr[0] = 0;
    for (int i = 0; i < n; i++) {
        if (i >= 4) {
            A.col_idx[pos] = i - 4;
            A.vals[pos++] = -0.35 * row_scale[i] * row_scale[i - 4];
        }
        if (i >= 1) {
            A.col_idx[pos] = i - 1;
            A.vals[pos++] = -0.95 * row_scale[i] * row_scale[i - 1];
        }
        double diag = 3.2 + 0.4 * sin(cast(double)(i + 1) * 0.13);
        A.col_idx[pos] = i;
        A.vals[pos++] = diag * row_scale[i] * row_scale[i];
        if (i + 1 < n) {
            A.col_idx[pos] = i + 1;
            A.vals[pos++] = -0.95 * row_scale[i] * row_scale[i + 1];
        }
        if (i + 4 < n) {
            A.col_idx[pos] = i + 4;
            A.vals[pos++] = -0.35 * row_scale[i] * row_scale[i + 4];
        }
        A.row_ptr[i + 1] = pos;
    }
    A.nnz = pos;
    glorp_free(row_scale);
    return A;
}

private ulong runSymmetricRuiz(int n) {
    SparseCsr A = buildBadlyScaledSymmetricCsr(n);
    double* d = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* s = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    for (int i = 0; i < n; i++) d[i] = 1.0;

    int iters = 0;
    double max_dev = 1.0;
    for (int k = 0; k < 40; k++) {
        iters = k + 1;
        max_dev = 0.0;
        for (int i = 0; i < n; i++) {
            double r_inf = 0.0;
            for (int p = A.row_ptr[i]; p < A.row_ptr[i + 1]; p++) {
                double av = fabs(A.vals[p]);
                if (av > r_inf) r_inf = av;
            }
            double dev = fabs(1.0 - r_inf);
            if (dev > max_dev) max_dev = dev;
            s[i] = (r_inf > 1e-30) ? (1.0 / sqrt(r_inf)) : 1.0;
        }
        if (max_dev < 1e-8) break;

        for (int i = 0; i < n; i++) {
            double si = s[i];
            d[i] *= si;
            for (int p = A.row_ptr[i]; p < A.row_ptr[i + 1]; p++) {
                int j = A.col_idx[p];
                A.vals[p] *= si * s[j];
            }
        }
    }

    /* Store cumulative scaling factors in Wasm 3.0 auxiliary memory64 */
    ruiz_aux_save_scales(d, 0UL, cast(ulong)n * double.sizeof);
    double scale_sum = ruiz_aux_log_sum(0UL, cast(ulong)n);

    /* Solve equilibrated system D A D y = D b via Conjugate Gradient */
    double* b = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* y = cast(double*)glorp_calloc(cast(size_t)n, double.sizeof);
    double* r = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* pvec = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* Ap = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);

    for (int i = 0; i < n; i++) {
        b[i] = d[i] * (sin(cast(double)(i + 1) * 0.19) + 0.3);
        r[i] = b[i];
        pvec[i] = r[i];
    }
    double rtr = 0.0;
    for (int i = 0; i < n; i++) rtr += r[i] * r[i];

    int cg_iters = 0;
    for (int it = 0; it < 64; it++) {
        cg_iters = it + 1;
        for (int i = 0; i < n; i++) {
            double acc = 0.0;
            for (int q = A.row_ptr[i]; q < A.row_ptr[i + 1]; q++) {
                acc += A.vals[q] * pvec[A.col_idx[q]];
            }
            Ap[i] = acc;
        }
        double pAp = 0.0;
        for (int i = 0; i < n; i++) pAp += pvec[i] * Ap[i];
        if (fabs(pAp) < 1e-30) break;
        double alpha = rtr / pAp;
        double rtr_new = 0.0;
        for (int i = 0; i < n; i++) {
            y[i] += alpha * pvec[i];
            r[i] -= alpha * Ap[i];
            rtr_new += r[i] * r[i];
        }
        if (sqrt(rtr_new) < 1e-10) break;
        double beta = rtr_new / rtr;
        for (int i = 0; i < n; i++) pvec[i] = r[i] + beta * pvec[i];
        rtr = rtr_new;
    }

    size_t qlen = cast(size_t)(n * 2 + 4);
    ulong* qbuf = cast(ulong*)glorp_malloc(qlen * ulong.sizeof);
    for (int i = 0; i < n; i++) {
        qbuf[i] = cast(ulong)quantize64(d[i], 1e5);
        qbuf[n + i] = cast(ulong)quantize64(y[i], 1e6);
    }
    qbuf[n * 2]     = cast(ulong)iters;
    qbuf[n * 2 + 1] = cast(ulong)cg_iters;
    qbuf[n * 2 + 2] = cast(ulong)quantize64(max_dev, 1e9);
    qbuf[n * 2 + 3] = cast(ulong)quantize64(scale_sum, 1e4);
    return XXH64(qbuf, qlen * ulong.sizeof, 0x73696e6b686f726eUL);
}

private ulong runAsymmetricDenseRuiz(int m, int n, ulong seed) {
    double* A = cast(double*)glorp_malloc(cast(size_t)(m * n) * double.sizeof);
    double* dr = cast(double*)glorp_malloc(cast(size_t)m * double.sizeof);
    double* dc = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* sr = cast(double*)glorp_malloc(cast(size_t)m * double.sizeof);
    double* sc = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);

    ulong rng = seed;
    for (int i = 0; i < m; i++) {
        dr[i] = 1.0;
        double r_bias = pow(10.0, -3.0 + 6.0 * (cast(double)i / cast(double)(m - 1)));
        for (int j = 0; j < n; j++) {
            double c_bias = pow(10.0, 2.5 - 5.0 * (cast(double)j / cast(double)(n - 1)));
            double u = (cast(double)(cast(long)(splitmix64(rng) >> 12)) / cast(double)(1UL << 51)) - 1.0;
            A[cast(size_t)i * n + j] = (u + 0.15 * cos(cast(double)((i + 1) * (j + 1)) * 0.11)) * r_bias * c_bias;
        }
    }
    for (int j = 0; j < n; j++) dc[j] = 1.0;

    int iters = 0;
    double max_dev = 1.0;
    for (int k = 0; k < 40; k++) {
        iters = k + 1;
        max_dev = 0.0;
        for (int j = 0; j < n; j++) sc[j] = 0.0;

        for (int i = 0; i < m; i++) {
            double r_inf = 0.0;
            double* row = A + cast(size_t)i * n;
            for (int j = 0; j < n; j++) {
                double av = fabs(row[j]);
                if (av > r_inf) r_inf = av;
                if (av > sc[j]) sc[j] = av;
            }
            double dev = fabs(1.0 - r_inf);
            if (dev > max_dev) max_dev = dev;
            sr[i] = (r_inf > 1e-30) ? (1.0 / sqrt(r_inf)) : 1.0;
        }
        for (int j = 0; j < n; j++) {
            double c_inf = sc[j];
            double dev = fabs(1.0 - c_inf);
            if (dev > max_dev) max_dev = dev;
            sc[j] = (c_inf > 1e-30) ? (1.0 / sqrt(c_inf)) : 1.0;
        }
        if (max_dev < 1e-7) break;

        for (int i = 0; i < m; i++) {
            dr[i] *= sr[i];
            double* row = A + cast(size_t)i * n;
            for (int j = 0; j < n; j++) {
                row[j] *= sr[i] * sc[j];
            }
        }
        for (int j = 0; j < n; j++) dc[j] *= sc[j];
    }

    ruiz_aux_save_scales(dr, 4096UL, cast(ulong)m * double.sizeof);
    ruiz_aux_save_scales(dc, 8192UL, cast(ulong)n * double.sizeof);

    size_t qlen = cast(size_t)(m + n + 2);
    ulong* qbuf = cast(ulong*)glorp_malloc(qlen * ulong.sizeof);
    for (int i = 0; i < m; i++) qbuf[i] = cast(ulong)quantize64(dr[i], 1e5);
    for (int j = 0; j < n; j++) qbuf[m + j] = cast(ulong)quantize64(dc[j], 1e5);
    qbuf[m + n]     = cast(ulong)iters;
    qbuf[m + n + 1] = cast(ulong)quantize64(max_dev, 1e9);
    return XXH64(qbuf, qlen * ulong.sizeof, seed);
}

extern (C) ulong benchmark() {
    glorp_heap_reset();
    ruiz_aux_reset();
    ulong h1 = runSymmetricRuiz(256);
    ulong h2 = runAsymmetricDenseRuiz(64, 96, 0x9988776655443322UL);
    ulong[2] pair = [h1, h2];
    return XXH64(pair.ptr, pair.sizeof, 0x1122334455667788UL);
}
