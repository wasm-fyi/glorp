int isqrt_g(int x) {
    if (x <= 0) return 0;
    int r = 1;
    for (; r * r < x && r < 46340; ) r = r << 1;
    for (int it = 0; it < 10; it++) {
        if (r == 0) return 1;
        int nr = (r + x / r) >> 1;
        if (nr >= r) break;
        r = nr;
    }
    return r;
}

extern int benchmark() {
    int *px = (int *)1024;
    int *py = (int *)2048;
    int *vx = (int *)3072;
    int *vy = (int *)4096;
    int *mass = (int *)5120;
    int *ax = (int *)6144;
    int *ay = (int *)7168;
    int n = 32;
    int seed = 99887766;

    for (int i = 0; i < n; i++) {
        seed = seed * 1664525 + 1013904223;
        px[i] = ((seed >> 18) & 1023) - 512;
        seed = seed * 1664525 + 1013904223;
        py[i] = ((seed >> 18) & 1023) - 512;
        vx[i] = -py[i] / 16;
        vy[i] = px[i] / 16;
        mass[i] = 16 + ((i * 7) & 31);
    }

    for (int step = 0; step < 28; step++) {
        for (int i = 0; i < n; i++) {
            ax[i] = 0;
            ay[i] = 0;
        }
        for (int i = 0; i < n; i++) {
            for (int j = i + 1; j < n; j++) {
                int dx = px[j] - px[i];
                int dy = py[j] - py[i];
                int r2 = dx * dx + dy * dy + 256;
                int r = isqrt_g(r2);
                int denom = (r2 * r) >> 8;
                if (denom < 64) denom = 64;
                int fx = (dx * 4096) / denom;
                int fy = (dy * 4096) / denom;
                ax[i] += (fx * mass[j]) >> 5;
                ay[i] += (fy * mass[j]) >> 5;
                ax[j] -= (fx * mass[i]) >> 5;
                ay[j] -= (fy * mass[i]) >> 5;
            }
        }
        for (int i = 0; i < n; i++) {
            vx[i] += ax[i] >> 4;
            vy[i] += ay[i] >> 4;
            px[i] += vx[i] >> 4;
            py[i] += vy[i] >> 4;
        }
    }

    int digest = 5381;
    for (int i = 0; i < n; i++) {
        digest = ((digest << 5) + digest) ^ (px[i] + py[i] * 5 + vx[i] * 13 + vy[i] * 17);
    }
    return digest;
}
