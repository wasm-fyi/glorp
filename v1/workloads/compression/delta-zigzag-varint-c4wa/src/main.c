int lsr32(int x, int r) {
    return (int)(((unsigned int)x) >> ((unsigned int)r));
}

extern int benchmark() {
    int *series = (int *)1024;
    char *packed = (char *)8192;
    int *decoded = (int *)16384;
    int n = 1024;
    int i;
    int prev;
    int d;
    int zz;
    int pos = 0;
    int rpos = 0;
    int shift;
    int b;
    int acc;
    int ok = 1;
    int rng = 1431677610;
    int checksum = 1147326085;

    acc = 10000;
    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        d = ((rng >> 20) & 255) - 60;
        if ((i & 31) == 0) {
            d = d * 17;
        }
        acc = acc + d;
        series[i] = acc;
    }

    prev = 0;
    for (i = 0; i < n; i = i + 1) {
        d = series[i] - prev;
        prev = series[i];
        zz = (d << 1) ^ (d >> 31);
        for (; (zz & (-128)) != 0; ) {
            packed[pos] = (char)((zz & 127) | 128);
            pos = pos + 1;
            zz = lsr32(zz, 7);
        }
        packed[pos] = (char)(zz & 127);
        pos = pos + 1;
    }

    prev = 0;
    for (i = 0; i < n; i = i + 1) {
        zz = 0;
        shift = 0;
        for (; ; ) {
            b = ((int)packed[rpos]) & 255;
            rpos = rpos + 1;
            zz = zz | ((b & 127) << shift);
            if ((b & 128) == 0) {
                break;
            }
            shift = shift + 7;
        }
        d = lsr32(zz, 1) ^ (-(zz & 1));
        prev = prev + d;
        decoded[i] = prev;
        if (decoded[i] != series[i]) {
            ok = 0;
        }
    }

    for (i = 0; i < pos; i = i + 1) {
        checksum = (checksum * 16777619) ^ (((int)packed[i]) & 255);
    }
    return checksum ^ (pos * 13 + ok * 7919);
}
