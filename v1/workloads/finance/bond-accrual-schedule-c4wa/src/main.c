extern int benchmark() {
    int *face = (int *)1024;
    int *cpn_bps = (int *)2048;
    int *yld_bps = (int *)3072;
    int *periods = (int *)4096;
    int *disc = (int *)5120;
    int bonds = 32;
    int i;
    int p;

    for (i = 0; i < bonds; i = i + 1) {
        face[i] = 100000 + (i & 7) * 25000;
        cpn_bps[i] = 150 + (i * 19) % 350;
        yld_bps[i] = 180 + (i * 23) % 380;
        periods[i] = 12 + (i & 15) * 2;
        disc[i] = 2000 + (i * 317) % 6000;
    }

    int total_pv = 0;
    int total_accrual = 0;
    int acc = 0;

    for (i = 0; i < bonds; i = i + 1) {
        int n = periods[i];
        int cpn = (face[i] * cpn_bps[i]) / 10000;
        int amort_step = disc[i] / n;
        int book = face[i] - disc[i];
        int df = 10000;
        int pv = 0;

        for (p = 1; p <= n; p = p + 1) {
            df = (df * 10000) / (10000 + yld_bps[i]);
            int cf = cpn;
            if (p == n) {
                cf = cf + face[i];
            }
            pv = pv + (cf * df) / 10000;
            book = book + amort_step;
            total_accrual = total_accrual + cpn + amort_step;
        }
        total_pv = total_pv + (pv >> 4);
        acc = (acc * 31 + pv + book) & 2147483647;
    }

    return acc ^ (total_pv * 7) ^ total_accrual;
}
