extern int benchmark() {
    int *ex = (int *)1024;
    int *ey = (int *)2048;
    int *ew = (int *)3072;
    int *eh = (int *)4096;
    int *vx = (int *)5120;
    int *vy = (int *)6144;
    int *head = (int *)8192;
    int *n_ent = (int *)10240;
    int *n_nxt = (int *)16384;
    int n = 128;
    int grid = 16;
    int i;
    int tick;
    int gx0;
    int gy0;
    int gx1;
    int gy1;
    int cx;
    int cy;
    int cell;
    int pool;
    int a;
    int b;
    int ea;
    int eb;
    int pairs = 0;
    int rng = 963852741;
    int checksum = 316227766;

    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        ex[i] = (rng >> 18) & 239;
        ey[i] = (rng >> 10) & 239;
        ew[i] = 8 + ((rng >> 6) & 15);
        eh[i] = 8 + ((rng >> 2) & 15);
        rng = rng * 1664525 + 1013904223;
        vx[i] = ((rng >> 20) & 7) - 3;
        vy[i] = ((rng >> 14) & 7) - 3;
    }

    for (tick = 0; tick < 8; tick = tick + 1) {
        for (i = 0; i < 256; i = i + 1) {
            head[i] = -1;
        }
        pool = 0;

        for (i = 0; i < n; i = i + 1) {
            ex[i] = (ex[i] + vx[i]) & 239;
            ey[i] = (ey[i] + vy[i]) & 239;
            gx0 = ex[i] >> 4;
            gy0 = ey[i] >> 4;
            gx1 = (ex[i] + ew[i]) >> 4;
            gy1 = (ey[i] + eh[i]) >> 4;
            if (gx1 >= grid) {
                gx1 = grid - 1;
            }
            if (gy1 >= grid) {
                gy1 = grid - 1;
            }
            for (cy = gy0; cy <= gy1; cy = cy + 1) {
                for (cx = gx0; cx <= gx1; cx = cx + 1) {
                    if (pool < 1024) {
                        cell = cy * grid + cx;
                        n_ent[pool] = i;
                        n_nxt[pool] = head[cell];
                        head[cell] = pool;
                        pool = pool + 1;
                    }
                }
            }
        }

        for (cell = 0; cell < 256; cell = cell + 1) {
            a = head[cell];
            for (; a >= 0; ) {
                ea = n_ent[a];
                b = n_nxt[a];
                for (; b >= 0; ) {
                    eb = n_ent[b];
                    if (ex[ea] < ex[eb] + ew[eb] && ex[eb] < ex[ea] + ew[ea] && ey[ea] < ey[eb] + eh[eb] && ey[eb] < ey[ea] + eh[ea]) {
                        pairs = pairs + 1;
                        checksum = (checksum * 16777619) ^ (ea * 257 + eb + tick);
                    }
                    b = n_nxt[b];
                }
                a = n_nxt[a];
            }
        }
    }
    return checksum ^ (pairs * 4099);
}
