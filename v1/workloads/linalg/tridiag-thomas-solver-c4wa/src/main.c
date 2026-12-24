extern int benchmark() {
    int *sub = (int *)1024;
    int *diag = (int *)2048;
    int *sup = (int *)3072;
    int *rhs = (int *)4096;
    int *cp = (int *)5120;
    int *dp = (int *)6144;
    int *x = (int *)7168;
    int n = 256;
    int seed = 51505150;
    int digest = 5381;

    for (int s = 0; s < 20; s++) {
        for (int i = 0; i < n; i++) {
            seed = seed * 1664525 + 1013904223;
            sub[i] = ((seed >> 18) & 511) - 256;
            seed = seed * 1664525 + 1013904223;
            sup[i] = ((seed >> 18) & 511) - 256;
            diag[i] = 2048 + ((seed >> 20) & 511);
            seed = seed * 1664525 + 1013904223;
            rhs[i] = (((seed >> 16) & 1023) - 512) * 8;
        }
        sub[0] = 0;
        sup[n - 1] = 0;

        cp[0] = (sup[0] * 256) / diag[0];
        dp[0] = (rhs[0] * 256) / diag[0];

        for (int i = 1; i < n; i++) {
            int denom = diag[i] - ((sub[i] * cp[i - 1]) / 256);
            if (denom == 0) denom = 1;
            cp[i] = (sup[i] * 256) / denom;
            dp[i] = ((rhs[i] - ((sub[i] * dp[i - 1]) / 256)) * 256) / denom;
        }

        x[n - 1] = dp[n - 1];
        for (int i = n - 2; i >= 0; i--) {
            x[i] = dp[i] - ((cp[i] * x[i + 1]) / 256);
        }

        for (int i = 0; i < n; i++) {
            digest = ((digest << 5) + digest) ^ x[i];
        }
    }

    return digest;
}
