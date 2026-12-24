extern int benchmark() {
    int *col_a = (int *)1024;
    int *col_b = (int *)10240;
    int *col_c = (int *)19456;
    int *col_d = (int *)28672;
    int *sel = (int *)37888;
    int n = 2048;
    int nwords = 64;
    int i;
    int w;
    int b;
    int q;
    int la;
    int ha;
    int lb;
    int hb;
    int lc;
    int ld;
    int idx;
    int bits;
    int matches;
    int agg;
    int rng = 606060606;
    int checksum = 51505150;

    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        col_a[i] = (int)((rng >> 20) & 1023);
        rng = rng * 1664525 + 1013904223;
        col_b[i] = (int)((rng >> 20) & 1023);
        rng = rng * 1664525 + 1013904223;
        col_c[i] = (int)((rng >> 22) & 255);
        col_d[i] = (int)((rng >> 16) & 15);
    }

    for (q = 0; q < 8; q = q + 1) {
        la = q * 80;
        ha = la + 420;
        lb = (q * 95) & 511;
        hb = lb + 480;
        lc = 40 + q * 12;
        ld = q & 15;
        matches = 0;
        agg = 0;

        for (w = 0; w < nwords; w = w + 1) {
            bits = 0;
            for (b = 0; b < 32; b = b + 1) {
                idx = (w << 5) + b;
                if (col_a[idx] >= la && col_a[idx] <= ha && col_b[idx] >= lb && col_b[idx] <= hb && col_c[idx] >= lc && col_d[idx] != ld) {
                    bits = bits | (((int)1) << b);
                }
            }
            sel[w] = bits;
        }

        for (w = 0; w < nwords; w = w + 1) {
            bits = sel[w];
            for (b = 0; b < 32 && bits != 0; b = b + 1) {
                if ((bits & 1) != 0) {
                    matches = matches + 1;
                    agg = agg + col_a[(w << 5) + b];
                }
                bits = bits >> 1;
            }
        }
        checksum = (checksum * 16777619) ^ (matches * 4099 + agg);
    }
    return checksum;
}
