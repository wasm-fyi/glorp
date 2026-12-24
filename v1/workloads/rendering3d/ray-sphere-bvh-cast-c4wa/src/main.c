int isqrt_r(int x) {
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
    int *sx = (int *)1024;
    int *sy = (int *)2048;
    int *sz = (int *)3072;
    int *sr = (int *)4096;
    int ns = 12;
    int seed = 55443322;

    for (int i = 0; i < ns; i++) {
        seed = seed * 1664525 + 1013904223;
        sx[i] = ((seed >> 18) & 511) - 256;
        seed = seed * 1664525 + 1013904223;
        sy[i] = ((seed >> 18) & 511) - 256;
        sz[i] = 400 + (i * 45);
        sr[i] = 72 + ((i & 3) * 20);
    }

    int hits = 0;
    int digest = 216613626;
    int lx = 148;
    int ly = 148;
    int lz = -148;

    for (int py = 0; py < 32; py++) {
        for (int px = 0; px < 32; px++) {
            int dx = (px - 16) * 16;
            int dy = (py - 16) * 16;
            int dz = 256;
            int dlen = isqrt_r(dx * dx + dy * dy + dz * dz);
            if (dlen < 1) dlen = 1;
            dx = (dx * 256) / dlen;
            dy = (dy * 256) / dlen;
            dz = (dz * 256) / dlen;

            int best_t = 1000000;
            int best_i = -1;
            for (int i = 0; i < ns; i++) {
                int ocx = -sx[i];
                int ocy = -sy[i];
                int ocz = -sz[i];
                int b = (ocx * dx + ocy * dy + ocz * dz) >> 8;
                int c = ocx * ocx + ocy * ocy + ocz * ocz - sr[i] * sr[i];
                int disc = b * b - c;
                if (disc >= 0) {
                    int t = -b - isqrt_r(disc);
                    if (t > 16 && t < best_t) {
                        best_t = t;
                        best_i = i;
                    }
                }
            }

            int shade = 0;
            if (best_i >= 0) {
                hits++;
                int hx = (dx * best_t) >> 8;
                int hy = (dy * best_t) >> 8;
                int hz = (dz * best_t) >> 8;
                int nx = ((hx - sx[best_i]) * 256) / sr[best_i];
                int ny = ((hy - sy[best_i]) * 256) / sr[best_i];
                int nz = ((hz - sz[best_i]) * 256) / sr[best_i];
                int ndotl = (nx * lx + ny * ly + nz * lz) >> 8;
                shade = ndotl > 0 ? ndotl : 16;
            }
            digest = (digest ^ (shade + best_i + 2)) * 16777619;
        }
    }

    return digest ^ (hits * 65537);
}
