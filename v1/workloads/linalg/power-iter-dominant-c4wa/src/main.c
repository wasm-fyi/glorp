int iabs_p(int x) {
    return x < 0 ? -x : x;
}

extern int benchmark() {
    int *M = (int *)1024;
    int *v = (int *)4096;
    int *w = (int *)5120;
    int n = 24;
    int seed = 24681357;
    int acc = 216613626;

    for (int trial = 0; trial < 8; trial++) {
        for (int i = 0; i < n; i++) {
            for (int j = i; j < n; j++) {
                seed = seed * 1664525 + 1013904223;
                int val = 4 + ((seed >> 20) & 31);
                if (i == j) val += 120 + i * 3;
                M[i * n + j] = val;
                M[j * n + i] = val;
            }
            v[i] = 256 + ((i * 17 + trial * 11) & 127);
        }

        int eig = 0;
        for (int iter = 0; iter < 24; iter++) {
            int max_abs = 1;
            for (int i = 0; i < n; i++) {
                int sum = 0;
                int row = i * n;
                for (int j = 0; j < n; j++) {
                    sum += (M[row + j] * v[j]) >> 8;
                }
                w[i] = sum;
                int a = iabs_p(sum);
                if (a > max_abs) max_abs = a;
            }

            int num = 0;
            int den = 0;
            for (int i = 0; i < n; i++) {
                num += (v[i] * w[i]) >> 8;
                den += (v[i] * v[i]) >> 8;
            }
            if (den == 0) den = 1;
            eig = (num * 256) / den;

            for (int i = 0; i < n; i++) {
                v[i] = (w[i] * 1024) / max_abs;
            }
        }

        acc = (acc ^ eig) * 16777619;
        for (int i = 0; i < n; i++) {
            acc = (acc ^ v[i]) * 16777619;
        }
    }

    return acc;
}
