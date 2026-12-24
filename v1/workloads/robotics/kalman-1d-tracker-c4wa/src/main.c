extern int benchmark() {
    int *meas = (int *)1024;
    int *est_x = (int *)5120;
    int n = 512;
    int i;
    int run;
    int seed = 987654321;
    int acc = -2128831035;

    for (run = 0; run < 10; run++) {
        int true_x = run * 1000;
        int true_v = 45 + run * 7;
        int x = true_x;
        int v = 0;
        int p00 = 1024;
        int p01 = 0;
        int p11 = 256;
        int q00 = 16;
        int q11 = 8;
        int r_var = 400;

        for (i = 0; i < n; i++) {
            int noise;
            if ((i & 63) == 0) true_v = -true_v + 13;
            true_x += true_v;
            seed = seed * 1664525 + 1013904223;
            noise = (int)((seed >> 20) & 255) - 128;
            meas[i] = true_x + noise;
        }

        for (i = 0; i < n; i++) {
            int x_pred = x + v;
            int v_pred = v;
            int np00 = p00 + 2 * p01 + p11 + q00;
            int np01 = p01 + p11;
            int np11 = p11 + q11;
            int s = np00 + r_var;
            int k0;
            int k1;
            int innov;

            if (s < 1) s = 1;
            k0 = (np00 << 8) / s;
            k1 = (np01 << 8) / s;
            innov = meas[i] - x_pred;

            x = x_pred + ((k0 * innov) >> 8);
            v = v_pred + ((k1 * innov) >> 8);

            p00 = np00 - ((k0 * np00) >> 8);
            p01 = np01 - ((k0 * np01) >> 8);
            p11 = np11 - ((k1 * np01) >> 8);
            if (p00 < 1) p00 = 1;
            if (p11 < 1) p11 = 1;

            est_x[i] = x;
        }

        for (i = 0; i < n; i++) {
            acc = (acc ^ est_x[i]) * 16777619;
        }
    }
    return (int)acc;
}
