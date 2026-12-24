int iabs(int x) {
    return x < 0 ? -x : x;
}

extern int benchmark() {
    int *A = (int *)1024;
    int *b = (int *)3072;
    int *x = (int *)4096;
    int n = 16;
    int seed = 11223344;
    int digest = 216613626;

    for (int sys = 0; sys < 16; sys++) {
        for (int i = 0; i < n; i++) {
            int row_abs = 0;
            for (int j = 0; j < n; j++) {
                seed = seed * 1664525 + 1013904223;
                int v = ((seed >> 18) & 127) - 64;
                if (i != j) {
                    A[i * n + j] = v;
                    row_abs += iabs(v);
                }
            }
            A[i * n + i] = row_abs + 2048 + ((sys * 37 + i * 13) & 255);
            seed = seed * 1664525 + 1013904223;
            b[i] = (((seed >> 16) & 1023) - 512) * 16;
        }

        for (int k = 0; k < n; k++) {
            int piv = k;
            int max_v = iabs(A[k * n + k]);
            for (int i = k + 1; i < n; i++) {
                int av = iabs(A[i * n + k]);
                if (av > max_v) {
                    max_v = av;
                    piv = i;
                }
            }
            if (piv != k) {
                for (int j = 0; j < n; j++) {
                    int t = A[k * n + j];
                    A[k * n + j] = A[piv * n + j];
                    A[piv * n + j] = t;
                }
                int tb = b[k];
                b[k] = b[piv];
                b[piv] = tb;
            }

            int diag = A[k * n + k];
            if (diag == 0) diag = 1;
            for (int i = k + 1; i < n; i++) {
                int factor = (A[i * n + k] * 256) / diag;
                A[i * n + k] = factor;
                for (int j = k + 1; j < n; j++) {
                    A[i * n + j] -= (factor * A[k * n + j]) / 256;
                }
                b[i] -= (factor * b[k]) / 256;
            }
        }

        for (int i = n - 1; i >= 0; i--) {
            int sum = b[i];
            for (int j = i + 1; j < n; j++) {
                sum -= (A[i * n + j] * x[j]) / 256;
            }
            int diag = A[i * n + i];
            if (diag == 0) diag = 1;
            x[i] = (sum * 256) / diag;
            digest = (digest ^ x[i]) * 16777619;
        }
    }

    return digest;
}
