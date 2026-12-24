extern int benchmark() {
    int *px = (int *)1024;
    int *py = (int *)2048;
    int *vx = (int *)3072;
    int *vy = (int *)4096;
    int *nvx = (int *)5120;
    int *nvy = (int *)6144;
    int n = 48;
    int i;
    int j;
    int step;

    for (i = 0; i < n; i = i + 1) {
        px[i] = (i * 197 + 41) & 1023;
        py[i] = (i * 313 + 83) & 1023;
        vx[i] = ((i * 23) & 31) - 16;
        vy[i] = ((i * 37) & 31) - 16;
    }

    for (step = 0; step < 16; step = step + 1) {
        for (i = 0; i < n; i = i + 1) {
            int sep_x = 0;
            int sep_y = 0;
            int ali_x = 0;
            int ali_y = 0;
            int coh_x = 0;
            int coh_y = 0;
            int cnt = 0;

            for (j = 0; j < n; j = j + 1) {
                if (i == j) {
                    continue;
                }
                int dx = px[j] - px[i];
                int dy = py[j] - py[i];
                int d2 = dx * dx + dy * dy;
                if (d2 < 16384) {
                    ali_x = ali_x + vx[j];
                    ali_y = ali_y + vy[j];
                    coh_x = coh_x + px[j];
                    coh_y = coh_y + py[j];
                    cnt = cnt + 1;
                    if (d2 < 1024) {
                        sep_x = sep_x - dx;
                        sep_y = sep_y - dy;
                    }
                }
            }

            int ax = sep_x >> 3;
            int ay = sep_y >> 3;
            if (cnt > 0) {
                ax = ax + ((ali_x / cnt - vx[i]) >> 3) + ((coh_x / cnt - px[i]) >> 5);
                ay = ay + ((ali_y / cnt - vy[i]) >> 3) + ((coh_y / cnt - py[i]) >> 5);
            }

            int tvx = vx[i] + ax;
            int tvy = vy[i] + ay;
            if (tvx > 24) { tvx = 24; }
            if (tvx < -24) { tvx = -24; }
            if (tvy > 24) { tvy = 24; }
            if (tvy < -24) { tvy = -24; }
            nvx[i] = tvx;
            nvy[i] = tvy;
        }

        for (i = 0; i < n; i = i + 1) {
            vx[i] = nvx[i];
            vy[i] = nvy[i];
            px[i] = (px[i] + vx[i]) & 1023;
            py[i] = (py[i] + vy[i]) & 1023;
        }
    }

    int acc = 0;
    for (i = 0; i < n; i = i + 1) {
        acc = (acc * 31 + px[i] + py[i] + vx[i] + vy[i]) & 2147483647;
    }
    return acc;
}
