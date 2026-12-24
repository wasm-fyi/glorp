extern int benchmark() {
    int *f0 = (int *)1024;
    int *f1 = (int *)2048;
    int *f2 = (int *)3072;
    int *t0 = (int *)4096;
    int *t1 = (int *)5120;
    int *t2 = (int *)6144;
    int n = 64;
    int i;
    int step;

    for (i = 0; i < n; i = i + 1) {
        int rho = 1200;
        if (i >= 24 && i < 40) {
            rho = 1800;
        }
        f0[i] = (rho * 2) / 3;
        f1[i] = rho / 6;
        f2[i] = rho - f0[i] - f1[i];
    }

    for (step = 0; step < 100; step = step + 1) {
        for (i = 0; i < n; i = i + 1) {
            int rho = f0[i] + f1[i] + f2[i];
            int j = f1[i] - f2[i];

            int feq0 = (rho * 2) / 3;
            int feq1 = (rho / 6) + (j >> 1);
            int feq2 = (rho / 6) - (j >> 1);

            t0[i] = f0[i] + ((feq0 - f0[i]) >> 1);
            t1[i] = f1[i] + ((feq1 - f1[i]) >> 1);
            t2[i] = f2[i] + ((feq2 - f2[i]) >> 1);
        }

        for (i = 0; i < n; i = i + 1) {
            int left = (i + n - 1) & 63;
            int right = (i + 1) & 63;
            f0[i] = t0[i];
            f1[i] = t1[left];
            f2[i] = t2[right];
        }
    }

    int acc = 0;
    for (i = 0; i < n; i = i + 1) {
        int rho = f0[i] + f1[i] + f2[i];
        int j = f1[i] - f2[i];
        acc = (acc * 33 + rho + j) & 2147483647;
    }
    return acc;
}
