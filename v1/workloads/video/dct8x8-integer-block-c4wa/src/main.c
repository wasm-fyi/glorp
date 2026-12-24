int dct1d_8(int *in, int *out, int stride_in, int stride_out, int *cos_tab) {
    int u;
    int x;
    for (u = 0; u < 8; u++) {
        int sum = 0;
        for (x = 0; x < 8; x++) {
            sum += in[x * stride_in] * cos_tab[u * 8 + x];
        }
        if (u == 0) sum = (sum * 181) >> 8;
        out[u * stride_out] = sum >> 9;
    }
    return 0;
}

extern int benchmark() {
    int *cos_tab = (int *)1024;
    int *blk = (int *)2048;
    int *tmp = (int *)3072;
    int *dct = (int *)4096;
    int u;
    int x;
    int mb;
    int seed = 99887766;
    int acc = -2128831035;

    for (u = 0; u < 8; u++) {
        for (x = 0; x < 8; x++) {
            int deg = (((2 * x + 1) * u * 180) >> 4) % 360;
            int a = (deg + 90) % 360;
            int sign = 1;
            if (a >= 180) {
                a -= 180;
                sign = -1;
            }
            cos_tab[u * 8 + x] = sign * ((4 * a * (180 - a) * 256) / (40500 - a * (180 - a)));
        }
    }

    for (mb = 0; mb < 96; mb++) {
        int i;
        for (i = 0; i < 64; i++) {
            seed = seed * 1664525 + 1013904223;
            blk[i] = ((seed >> 16) & 255) - 128;
        }
        for (i = 0; i < 8; i++) {
            dct1d_8(blk + i * 8, tmp + i * 8, 1, 1, cos_tab);
        }
        for (i = 0; i < 8; i++) {
            dct1d_8(tmp + i, dct + i, 8, 8, cos_tab);
        }
        for (i = 0; i < 64; i++) {
            int q = 8 + ((i >> 3) + (i & 7)) * 3;
            int qv = dct[i] / q;
            acc = (acc ^ (qv * 31 + i)) * 16777619;
        }
    }
    return acc;
}
