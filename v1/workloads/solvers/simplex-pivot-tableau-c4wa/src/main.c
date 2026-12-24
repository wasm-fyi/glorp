extern int benchmark() {
    int *tab = (int *)1024;
    int rows = 5;
    int cols = 9;
    int trial;
    int acc = -2128831035;

    for (trial = 0; trial < 48; trial++) {
        int r;
        int c;
        int iter;
        for (r = 0; r < rows * cols; r++) tab[r] = 0;

        for (r = 0; r < 4; r++) {
            for (c = 0; c < 4; c++) {
                tab[r * cols + c] = (((r * 7 + c * 5 + trial) & 7) + 1) * 16;
            }
            tab[r * cols + (4 + r)] = 256;
            tab[r * cols + 8] = (120 + r * 35 + (trial & 15) * 4) * 16;
        }
        for (c = 0; c < 4; c++) {
            tab[4 * cols + c] = -(((c * 13 + trial * 3) & 31) + 12) * 16;
        }

        for (iter = 0; iter < 12; iter++) {
            int pcol = -1;
            int min_c = 0;
            int prow = -1;
            int min_ratio = 2000000000;
            int piv;

            for (c = 0; c < 8; c++) {
                int v = tab[4 * cols + c];
                if (v < min_c) {
                    min_c = v;
                    pcol = c;
                }
            }
            if (pcol < 0) break;

            for (r = 0; r < 4; r++) {
                int a = tab[r * cols + pcol];
                int b = tab[r * cols + 8];
                if (a > 0 && b >= 0) {
                    int ratio = (b << 8) / a;
                    if (ratio < min_ratio) {
                        min_ratio = ratio;
                        prow = r;
                    }
                }
            }
            if (prow < 0) break;

            piv = tab[prow * cols + pcol];
            if (piv == 0) break;

            for (c = 0; c < cols; c++) {
                tab[prow * cols + c] = (tab[prow * cols + c] << 8) / piv;
            }
            for (r = 0; r < rows; r++) {
                if (r != prow) {
                    int factor = tab[r * cols + pcol];
                    if (factor != 0) {
                        for (c = 0; c < cols; c++) {
                            tab[r * cols + c] -= (factor * tab[prow * cols + c]) >> 8;
                        }
                    }
                }
            }
        }
        acc = (acc ^ (tab[4 * cols + 8] + tab[8])) * 16777619;
    }
    return acc;
}
