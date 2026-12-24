int iabs(int v) {
    return v < 0 ? -v : v;
}

extern int benchmark() {
    int *blk = (int *)1024;
    int *top = (int *)2048;
    int *left = (int *)2112;
    int round;
    int seed = 51525354;
    int acc = -2128831035;

    for (round = 0; round < 256; round++) {
        int r;
        int c;
        int dc_sum = 0;
        int dc;
        int sad_dc = 0;
        int sad_h = 0;
        int sad_v = 0;
        int sad_p = 0;
        int best_mode = 0;
        int best_sad;

        for (c = 0; c < 9; c++) {
            seed = seed * 1664525 + 1013904223;
            top[c] = (seed >> 16) & 255;
            seed = seed * 1664525 + 1013904223;
            left[c] = (seed >> 16) & 255;
        }
        for (c = 0; c < 8; c++) dc_sum += top[c] + left[c];
        dc = (dc_sum + 8) >> 4;

        for (r = 0; r < 8; r++) {
            for (c = 0; c < 8; c++) {
                int base = ((top[c] + left[r]) >> 1);
                seed = seed * 1664525 + 1013904223;
                int v = base + (((seed >> 16) & 31) - 16);
                if (v < 0) v = 0;
                if (v > 255) v = 255;
                blk[r * 8 + c] = v;
            }
        }

        for (r = 0; r < 8; r++) {
            for (c = 0; c < 8; c++) {
                int orig = blk[r * 8 + c];
                int ph = (7 - c) * left[r] + (c + 1) * top[8];
                int pv = (7 - r) * top[c] + (r + 1) * left[8];
                int planar = (ph + pv + 8) >> 4;
                sad_dc += iabs(orig - dc);
                sad_h += iabs(orig - left[r]);
                sad_v += iabs(orig - top[c]);
                sad_p += iabs(orig - planar);
            }
        }

        best_sad = sad_dc;
        if (sad_h < best_sad) { best_sad = sad_h; best_mode = 1; }
        if (sad_v < best_sad) { best_sad = sad_v; best_mode = 2; }
        if (sad_p < best_sad) { best_sad = sad_p; best_mode = 3; }

        acc = (acc ^ (best_sad * 13 + best_mode * 7 + dc)) * 16777619;
    }
    return acc;
}
