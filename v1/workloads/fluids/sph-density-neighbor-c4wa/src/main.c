extern int benchmark() {
    int *px = (int *)1024;
    int *py = (int *)2048;
    int *vx = (int *)3072;
    int *vy = (int *)4096;
    int *rho = (int *)5120;
    int *fx = (int *)6144;
    int *fy = (int *)7168;
    int n = 48;
    int i;
    int j;
    int step;

    for (i = 0; i < n; i = i + 1) {
        px[i] = 128 + (i & 7) * 96 + (i >> 3) * 11;
        py[i] = 128 + (i >> 3) * 96;
        vx[i] = ((i * 13) & 31) - 16;
        vy[i] = ((i * 19) & 31) - 16;
    }

    int h2 = 32768;
    for (step = 0; step < 12; step = step + 1) {
        for (i = 0; i < n; i = i + 1) {
            rho[i] = 1024;
            fx[i] = 0;
            fy[i] = 12;
        }

        for (i = 0; i < n; i = i + 1) {
            for (j = i + 1; j < n; j = j + 1) {
                int dx = px[i] - px[j];
                int dy = py[i] - py[j];
                int r2 = dx * dx + dy * dy;
                if (r2 < h2) {
                    int q = (h2 - r2) >> 7;
                    int w = (q * q) >> 8;
                    rho[i] = rho[i] + w;
                    rho[j] = rho[j] + w;
                }
            }
        }

        for (i = 0; i < n; i = i + 1) {
            for (j = i + 1; j < n; j = j + 1) {
                int dx = px[i] - px[j];
                int dy = py[i] - py[j];
                int r2 = dx * dx + dy * dy;
                if (r2 > 0 && r2 < h2) {
                    int psum = (rho[i] + rho[j] - 2048);
                    int grad = (h2 - r2) >> 10;
                    int fmag = (psum * grad) >> 11;
                    int dfx = (dx * fmag) >> 7;
                    int dfy = (dy * fmag) >> 7;
                    fx[i] = fx[i] + dfx;
                    fy[i] = fy[i] + dfy;
                    fx[j] = fx[j] - dfx;
                    fy[j] = fy[j] - dfy;
                }
            }
        }

        for (i = 0; i < n; i = i + 1) {
            vx[i] = vx[i] + (fx[i] >> 4);
            vy[i] = vy[i] + (fy[i] >> 4);
            px[i] = px[i] + (vx[i] >> 2);
            py[i] = py[i] + (vy[i] >> 2);
            if (px[i] < 0) { px[i] = 0; vx[i] = -vx[i] >> 1; }
            if (px[i] > 1024) { px[i] = 1024; vx[i] = -vx[i] >> 1; }
            if (py[i] < 0) { py[i] = 0; vy[i] = -vy[i] >> 1; }
            if (py[i] > 1024) { py[i] = 1024; vy[i] = -vy[i] >> 1; }
        }
    }

    int acc = 0;
    for (i = 0; i < n; i = i + 1) {
        acc = (acc * 31 + px[i] + py[i] + rho[i]) & 2147483647;
    }
    return acc;
}
