int sin_q10(int idx256) {
    int k = idx256 & 255;
    int sign = 1;
    int deg;
    if (k >= 128) {
        k -= 128;
        sign = -1;
    }
    deg = (k * 180) >> 7;
    return sign * ((4 * deg * (180 - deg) * 1024) / (40500 - deg * (180 - deg)));
}

int bitrev8(int x) {
    int r = 0;
    int b;
    for (b = 0; b < 8; b++) {
        r = (r << 1) | (x & 1);
        x = x >> 1;
    }
    return r;
}

extern int benchmark() {
    int *re = (int *)1024;
    int *im = (int *)2048;
    int *tw_re = (int *)3072;
    int *tw_im = (int *)4096;
    int n = 256;
    int i;
    int frame;
    int acc = -2128831035;

    for (i = 0; i < 128; i++) {
        tw_re[i] = sin_q10(i + 64);
        tw_im[i] = -sin_q10(i);
    }

    for (frame = 0; frame < 16; frame++) {
        int len;
        for (i = 0; i < n; i++) {
            re[i] = (sin_q10((i * (3 + frame)) & 255) >> 1) + (sin_q10((i * 17) & 255) >> 2);
            im[i] = 0;
        }

        for (i = 0; i < n; i++) {
            int j = bitrev8(i);
            if (j > i) {
                int tr = re[i];
                int ti = im[i];
                re[i] = re[j];
                im[i] = im[j];
                re[j] = tr;
                im[j] = ti;
            }
        }

        for (len = 2; len <= n; len = len << 1) {
            int half = len >> 1;
            int step = n / len;
            for (i = 0; i < n; i += len) {
                int k;
                for (k = 0; k < half; k++) {
                    int wr = tw_re[k * step];
                    int wi = tw_im[k * step];
                    int ur = re[i + k];
                    int ui = im[i + k];
                    int vr = (re[i + k + half] * wr - im[i + k + half] * wi) >> 10;
                    int vi = (re[i + k + half] * wi + im[i + k + half] * wr) >> 10;
                    re[i + k] = (ur + vr) >> 1;
                    im[i + k] = (ui + vi) >> 1;
                    re[i + k + half] = (ur - vr) >> 1;
                    im[i + k + half] = (ui - vi) >> 1;
                }
            }
        }

        for (i = 0; i < n; i++) {
            int mag2 = (re[i] * re[i] + im[i] * im[i]) >> 4;
            acc = (acc ^ mag2) * 16777619;
        }
    }
    return (int)acc;
}
