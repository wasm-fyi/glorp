int iabs_b(int x) {
    return x < 0 ? -x : x;
}

extern int benchmark() {
    int *px = (int *)1024;
    int *py = (int *)2048;
    int *vx = (int *)3072;
    int *vy = (int *)4096;
    int *hw = (int *)5120;
    int *hh = (int *)6144;
    int n = 24;
    int lim = 4096;
    int seed = 22334455;

    for (int i = 0; i < n; i++) {
        seed = seed * 1664525 + 1013904223;
        px[i] = 256 + ((i % 6) * 620) + ((seed >> 20) & 63);
        py[i] = 256 + ((i / 6) * 850) + ((seed >> 14) & 63);
        seed = seed * 1664525 + 1013904223;
        vx[i] = ((seed >> 20) & 127) - 64;
        vy[i] = ((seed >> 13) & 127) - 64;
        hw[i] = 96 + ((i & 3) * 16);
        hh[i] = 96 + (((i + 1) & 3) * 16);
    }

    int collisions = 0;
    for (int step = 0; step < 80; step++) {
        for (int i = 0; i < n; i++) {
            px[i] += vx[i];
            py[i] += vy[i];
            if (px[i] - hw[i] < 0) {
                px[i] = hw[i];
                vx[i] = -(vx[i] * 7) / 8;
            } else if (px[i] + hw[i] > lim) {
                px[i] = lim - hw[i];
                vx[i] = -(vx[i] * 7) / 8;
            }
            if (py[i] - hh[i] < 0) {
                py[i] = hh[i];
                vy[i] = -(vy[i] * 7) / 8;
            } else if (py[i] + hh[i] > lim) {
                py[i] = lim - hh[i];
                vy[i] = -(vy[i] * 7) / 8;
            }
        }

        for (int i = 0; i < n; i++) {
            for (int j = i + 1; j < n; j++) {
                int dx = px[j] - px[i];
                int dy = py[j] - py[i];
                int ox = hw[i] + hw[j] - iabs_b(dx);
                int oy = hh[i] + hh[j] - iabs_b(dy);
                if (ox > 0 && oy > 0) {
                    collisions++;
                    if (ox < oy) {
                        int half = (ox >> 1) + 1;
                        if (dx < 0) half = -half;
                        px[i] -= half;
                        px[j] += half;
                        int tv = vx[i];
                        vx[i] = (vx[j] * 7) / 8;
                        vx[j] = (tv * 7) / 8;
                    } else {
                        int half = (oy >> 1) + 1;
                        if (dy < 0) half = -half;
                        py[i] -= half;
                        py[j] += half;
                        int tv = vy[i];
                        vy[i] = (vy[j] * 7) / 8;
                        vy[j] = (tv * 7) / 8;
                    }
                }
            }
        }
    }

    int digest = 5381;
    for (int i = 0; i < n; i++) {
        digest = ((digest << 5) + digest) ^ (px[i] + py[i] * 3 + vx[i] * 7 + vy[i] * 11);
    }
    return digest ^ (collisions * 65537);
}
