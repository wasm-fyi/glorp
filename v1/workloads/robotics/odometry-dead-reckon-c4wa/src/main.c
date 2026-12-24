int build_trig_lut(int *sin_lut, int *cos_lut) {
    int i;
    for (i = 0; i < 256; i++) {
        int a = (i * 360) >> 8;
        int sign = 1;
        int aa = a;
        int s;
        if (aa >= 180) {
            aa -= 180;
            sign = -1;
        }
        s = sign * ((4 * aa * (180 - aa) * 1024) / (40500 - aa * (180 - aa)));
        sin_lut[i] = s;
    }
    for (i = 0; i < 256; i++) {
        cos_lut[i] = sin_lut[(i + 64) & 255];
    }
    return 0;
}

extern int benchmark() {
    int *sin_lut = (int *)1024;
    int *cos_lut = (int *)2048;
    int *dl_ticks = (int *)3072;
    int *dr_ticks = (int *)7168;
    int n = 1024;
    int i;
    int x = 0;
    int y = 0;
    int theta = 0;
    int wheelbase = 320;
    int seed = 246813579;
    int acc = -2128831035;

    build_trig_lut(sin_lut, cos_lut);

    for (i = 0; i < n; i++) {
        int base = 24 + ((i >> 5) & 15);
        int turn;
        seed = seed * 1664525 + 1013904223;
        turn = (int)((seed >> 24) & 15) - 7;
        dl_ticks[i] = base + turn;
        dr_ticks[i] = base - turn;
    }

    for (i = 0; i < n; i++) {
        int dl = dl_ticks[i] * 8;
        int dr = dr_ticks[i] * 8;
        int ds = (dl + dr) >> 1;
        int dtheta = ((dr - dl) * 256) / wheelbase;
        int mid_idx = ((theta + (dtheta >> 1)) >> 4) & 255;
        int dx = (ds * cos_lut[mid_idx]) >> 10;
        int dy = (ds * sin_lut[mid_idx]) >> 10;
        x += dx;
        y += dy;
        theta = (theta + dtheta) & 4095;
        acc = (acc ^ (x + (y << 3) + theta)) * 16777619;
    }
    return (int)acc;
}
