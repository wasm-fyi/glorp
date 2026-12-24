void zero_buf(int *buf, int n) {
    int i;
    for (i = 0; i < n; i = i + 1) {
        buf[i] = 0;
    }
}

int comb_step(int *buf, int *pos, int len, int fb_q10, int input) {
    int p = *pos;
    int delayed = buf[p];
    int next = input + ((delayed * fb_q10) >> 10);
    buf[p] = next;
    p = p + 1;
    if (p >= len) {
        p = 0;
    }
    *pos = p;
    return delayed;
}

int allpass_step(int *buf, int *pos, int len, int gain_q10, int input) {
    int p = *pos;
    int delayed = buf[p];
    int v = input + ((delayed * gain_q10) >> 10);
    int out = delayed - ((v * gain_q10) >> 10);
    buf[p] = v;
    p = p + 1;
    if (p >= len) {
        p = 0;
    }
    *pos = p;
    return out;
}

extern int benchmark() {
    int *c0 = (int *)1024;
    int *c1 = (int *)2048;
    int *c2 = (int *)3072;
    int *c3 = (int *)4096;
    int *ap0 = (int *)5120;
    int *ap1 = (int *)6144;
    int *idx = (int *)7168;
    int n;
    int inp;
    int mix;
    int out;
    int checksum = 1437217740;

    zero_buf(c0, 128);
    zero_buf(c1, 160);
    zero_buf(c2, 192);
    zero_buf(c3, 224);
    zero_buf(ap0, 64);
    zero_buf(ap1, 64);
    zero_buf(idx, 8);

    for (n = 0; n < 2048; n = n + 1) {
        inp = 0;
        if ((n & 255) == 0) {
            inp = 4096 - ((n & 1024) >> 1);
        } else if ((n & 255) == 17) {
            inp = -2048;
        }
        mix = comb_step(c0, idx + 0, 113, 810, inp);
        mix = mix + comb_step(c1, idx + 1, 137, 790, inp);
        mix = mix + comb_step(c2, idx + 2, 163, 770, inp);
        mix = mix + comb_step(c3, idx + 3, 191, 750, inp);
        mix = mix >> 2;

        out = allpass_step(ap0, idx + 4, 37, 512, mix);
        out = allpass_step(ap1, idx + 5, 53, 512, out);
        checksum = (checksum * 16777619) ^ out;
    }
    return checksum;
}
