int eval_poly(int x, int c0, int c1, int c2, int c3) {
    int x2 = (x * x) >> 10;
    int x3 = (x2 * x) >> 10;
    return c0 + ((c1 * x) >> 10) + ((c2 * x2) >> 10) + ((c3 * x3) >> 10);
}

extern int benchmark() {
    int *r = (int *)1024;
    int max_k = 7;
    int trial;
    int acc = -2128831035;

    for (trial = 0; trial < 48; trial++) {
        int c0 = 1200 + trial * 17;
        int c1 = 800 - trial * 11;
        int c2 = 1500 + trial * 23;
        int c3 = 600 + trial * 7;
        int a = 0;
        int b = 1024;
        int h = b - a;
        int k;
        int m;

        for (k = 0; k < 64; k++) r[k] = 0;
        r[0] = ((eval_poly(a, c0, c1, c2, c3) + eval_poly(b, c0, c1, c2, c3)) * h) >> 11;

        for (k = 1; k < max_k; k++) {
            int panels = 1 << (k - 1);
            int sum = 0;
            int i;
            h = h >> 1;
            for (i = 1; i <= panels; i++) {
                int x = a + (2 * i - 1) * h;
                sum += eval_poly(x, c0, c1, c2, c3);
            }
            r[k * 8 + 0] = (r[(k - 1) * 8 + 0] >> 1) + ((sum * h) >> 10);

            int pow4 = 4;
            for (m = 1; m <= k; m++) {
                int prev = r[k * 8 + (m - 1)];
                int upper = r[(k - 1) * 8 + (m - 1)];
                r[k * 8 + m] = prev + (prev - upper) / (pow4 - 1);
                pow4 = pow4 << 2;
            }
        }

        acc = (acc ^ r[(max_k - 1) * 8 + (max_k - 1)]) * 16777619;
        acc = (acc ^ r[(max_k - 1) * 8 + 0]) * 16777619;
    }
    return (int)acc;
}
