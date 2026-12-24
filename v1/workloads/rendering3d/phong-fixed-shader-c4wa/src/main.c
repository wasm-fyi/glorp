int isqrt(int n) {
    int x = n;
    int y;
    if (n <= 0) return 0;
    y = (x + 1) >> 1;
    for (; y < x; ) {
        x = y;
        y = (x + n / x) >> 1;
    }
    return x;
}

int clamp255(int v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return v;
}

extern int benchmark() {
    int *nx = (int *)1024;
    int *ny = (int *)5120;
    int *nz = (int *)9216;
    int n = 512;
    int i;
    int pass;
    int seed = 135792468;
    int acc = -2128831035;

    for (i = 0; i < n; i++) {
        int x;
        int y;
        int z;
        int len;
        seed = seed * 1664525 + 1013904223;
        x = (int)((seed >> 16) & 511) - 256;
        seed = seed * 1664525 + 1013904223;
        y = (int)((seed >> 16) & 511) - 256;
        seed = seed * 1664525 + 1013904223;
        z = (int)((seed >> 16) & 255) + 32;
        len = isqrt(x * x + y * y + z * z);
        if (len < 1) len = 1;
        nx[i] = (x * 256) / len;
        ny[i] = (y * 256) / len;
        nz[i] = (z * 256) / len;
    }

    for (pass = 0; pass < 8; pass++) {
        int lx = (pass * 53 - 180);
        int ly = (pass * 37 - 120);
        int lz = 220;
        int llen = isqrt(lx * lx + ly * ly + lz * lz);
        int hx;
        int hy;
        int hz;
        int hlen;
        lx = (lx * 256) / llen;
        ly = (ly * 256) / llen;
        lz = (lz * 256) / llen;
        hx = lx;
        hy = ly;
        hz = lz + 256;
        hlen = isqrt(hx * hx + hy * hy + hz * hz);
        hx = (hx * 256) / hlen;
        hy = (hy * 256) / hlen;
        hz = (hz * 256) / hlen;

        for (i = 0; i < n; i++) {
            int ndotl = (nx[i] * lx + ny[i] * ly + nz[i] * lz) >> 8;
            int ndoth = (nx[i] * hx + ny[i] * hy + nz[i] * hz) >> 8;
            int diff;
            int spec;
            int s2;
            int s4;
            int s8;
            int r;
            int g;
            int b;
            if (ndotl < 0) ndotl = 0;
            if (ndoth < 0) ndoth = 0;
            s2 = (ndoth * ndoth) >> 8;
            s4 = (s2 * s2) >> 8;
            s8 = (s4 * s4) >> 8;
            diff = (ndotl * 190) >> 8;
            spec = (s8 * 140) >> 8;
            r = clamp255(24 + diff + spec);
            g = clamp255(20 + ((diff * 210) >> 8) + spec);
            b = clamp255(30 + ((diff * 160) >> 8) + spec);
            acc = (acc ^ ((r << 16) | (g << 8) | b)) * 16777619;
        }
    }
    return (int)acc;
}
