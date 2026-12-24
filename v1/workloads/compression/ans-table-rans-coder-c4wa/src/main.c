extern int benchmark() {
    int *freq = (int *)1024;
    int *cum = (int *)1088;
    int *lut = (int *)1280;
    int *syms = (int *)4096;
    char *buf = (char *)8192;
    int n = 512;
    int i;
    int j;
    int s;
    int bp = 0;
    int state = 65536;
    int f;
    int c;
    int limit;
    int slot;
    int ok = 1;
    int rng = 1111626551;
    int checksum = 1521486534;

    freq[0] = 96;
    freq[1] = 64;
    freq[2] = 36;
    freq[3] = 24;
    freq[4] = 16;
    freq[5] = 10;
    freq[6] = 6;
    freq[7] = 4;

    c = 0;
    for (i = 0; i < 8; i = i + 1) {
        cum[i] = c;
        for (j = 0; j < freq[i]; j = j + 1) {
            lut[c + j] = i;
        }
        c = c + freq[i];
    }

    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        syms[i] = lut[(rng >> 24) & 255];
    }

    for (i = n - 1; i >= 0; i = i - 1) {
        s = syms[i];
        f = freq[s];
        c = cum[s];
        limit = f << 16;
        for (; state >= limit; ) {
            buf[bp] = (char)(state & 255);
            bp = bp + 1;
            state = state >> 8;
        }
        state = ((state / f) << 8) + c + (state % f);
    }

    for (i = 0; i < bp; i = i + 1) {
        checksum = (checksum * 16777619) ^ (((int)buf[i]) & 255);
    }

    for (i = 0; i < n; i = i + 1) {
        slot = state & 255;
        s = lut[slot];
        if (s != syms[i]) {
            ok = 0;
        }
        f = freq[s];
        c = cum[s];
        state = f * (state >> 8) + slot - c;
        for (; state < 65536 && bp > 0; ) {
            bp = bp - 1;
            state = (state << 8) | (((int)buf[bp]) & 255);
        }
    }

    checksum = checksum ^ state ^ (ok * 12345);
    return checksum;
}
