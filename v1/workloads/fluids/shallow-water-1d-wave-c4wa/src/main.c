extern int benchmark() {
    int *h = (int *)1024;
    int *hu = (int *)2048;
    int *hn = (int *)3072;
    int *hun = (int *)4096;
    int n = 64;
    int i;
    int t;

    for (i = 0; i < n; i = i + 1) {
        if (i < 24) {
            h[i] = 1536;
        } else {
            h[i] = 1024;
        }
        hu[i] = 0;
    }

    int g_half = 512;
    for (t = 0; t < 80; t = t + 1) {
        for (i = 1; i < n - 1; i = i + 1) {
            int hl = h[i - 1];
            int hr = h[i + 1];
            int hul = hu[i - 1];
            int hur = hu[i + 1];

            int nh = ((hl + hr) >> 1) - ((hur - hul) >> 3);
            if (nh < 64) {
                nh = 64;
            }
            hn[i] = nh;

            int ul = (hul * 256) / hl;
            int ur = (hur * 256) / hr;
            int fl = ((hul * ul) >> 8) + ((g_half * hl * hl) >> 18);
            int fr = ((hur * ur) >> 8) + ((g_half * hr * hr) >> 18);
            hun[i] = ((hul + hur) >> 1) - ((fr - fl) >> 3);
        }

        hn[0] = hn[1];
        hun[0] = -hun[1];
        hn[n - 1] = hn[n - 2];
        hun[n - 1] = -hun[n - 2];

        for (i = 0; i < n; i = i + 1) {
            h[i] = hn[i];
            hu[i] = hun[i];
        }
    }

    int acc = 0;
    for (i = 0; i < n; i = i + 1) {
        acc = (acc * 31 + h[i] + hu[i]) & 2147483647;
    }
    return acc;
}
