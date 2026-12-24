extern int benchmark() {
    char *img = (char *)1024;
    int *hist = (int *)6144;
    int *lut = (int *)8192;
    int n = 4096;
    int seed = 42424242;
    int digest = 216613626;

    for (int frame = 0; frame < 6; frame++) {
        for (int i = 0; i < 256; i++) {
            hist[i] = 0;
        }

        int lo = 40 + frame * 12;
        for (int i = 0; i < n; i++) {
            seed = seed * 1664525 + 1013904223;
            int v = lo + (((seed >> 16) & 63) + ((seed >> 22) & 63)) / 2;
            if (v > 255) v = 255;
            img[i] = (char)v;
            hist[v] = hist[v] + 1;
        }

        int cdf = 0;
        int cdf_min = 0;
        for (int i = 0; i < 256; i++) {
            cdf += hist[i];
            if (cdf_min == 0 && cdf > 0) {
                cdf_min = cdf;
            }
            lut[i] = cdf;
        }

        int denom = n - cdf_min;
        if (denom <= 0) denom = 1;
        for (int i = 0; i < 256; i++) {
            int num = lut[i] - cdf_min;
            if (num < 0) num = 0;
            lut[i] = (num * 255 + denom / 2) / denom;
        }

        for (int i = 0; i < n; i++) {
            int eq = lut[(int)img[i] & 255];
            img[i] = (char)eq;
            digest = (digest ^ eq) * 16777619;
        }
    }

    return digest;
}
