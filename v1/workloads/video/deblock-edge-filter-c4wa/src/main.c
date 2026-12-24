int iabs(int v) {
    return v < 0 ? -v : v;
}

int clip_i(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

int filter_edge_line(int *img, int base, int step, int alpha, int beta, int tc0) {
    int p1 = img[base - 2 * step];
    int p0 = img[base - step];
    int q0 = img[base];
    int q1 = img[base + step];
    if (iabs(p0 - q0) < alpha && iabs(p1 - p0) < beta && iabs(q1 - q0) < beta) {
        int p2 = img[base - 3 * step];
        int q2 = img[base + 2 * step];
        int ap = iabs(p2 - p0) < beta ? 1 : 0;
        int aq = iabs(q2 - q0) < beta ? 1 : 0;
        int tc = tc0 + ap + aq;
        int delta = clip_i((((q0 - p0) << 2) + (p1 - q1) + 4) >> 3, -tc, tc);
        img[base - step] = clip_i(p0 + delta, 0, 255);
        img[base] = clip_i(q0 - delta, 0, 255);
        if (ap) {
            int dp = clip_i((p2 + ((p0 + q0 + 1) >> 1) - (p1 << 1)) >> 1, -tc0, tc0);
            img[base - 2 * step] = clip_i(p1 + dp, 0, 255);
        }
        if (aq) {
            int dq = clip_i((q2 + ((p0 + q0 + 1) >> 1) - (q1 << 1)) >> 1, -tc0, tc0);
            img[base + step] = clip_i(q1 + dq, 0, 255);
        }
        return 1;
    }
    return 0;
}

extern int benchmark() {
    int *img = (int *)1024;
    int w = 48;
    int h = 48;
    int x;
    int y;
    int pass;
    int seed = 17283940;
    int acc = -2128831035;

    for (y = 0; y < h; y++) {
        for (x = 0; x < w; x++) {
            int blk_bias = ((x >> 2) * 9 + (y >> 2) * 13) & 63;
            seed = seed * 1664525 + 1013904223;
            img[y * w + x] = clip_i(96 + blk_bias + (((seed >> 16) & 15) - 8), 0, 255);
        }
    }

    for (pass = 0; pass < 6; pass++) {
        int filtered = 0;
        for (x = 4; x < w; x += 4) {
            for (y = 0; y < h; y++) {
                int bs = ((x & 15) == 0) ? 3 : 2;
                filtered += filter_edge_line(img, y * w + x, 1, 24, 12, bs * 2);
            }
        }
        for (y = 4; y < h; y += 4) {
            for (x = 0; x < w; x++) {
                int bs = ((y & 15) == 0) ? 3 : 2;
                filtered += filter_edge_line(img, y * w + x, w, 24, 12, bs * 2);
            }
        }
        acc = (acc ^ filtered) * 16777619;
    }

    for (y = 0; y < h * w; y += 3) {
        acc = (acc ^ img[y]) * 16777619;
    }
    return acc;
}
