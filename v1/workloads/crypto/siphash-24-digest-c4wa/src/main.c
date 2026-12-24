long lsr64(long x, int b) {
    return (long)(((unsigned long)x) >> ((unsigned long)b));
}

long rotl64(long x, int b) {
    return (x << ((long)b)) | lsr64(x, 64 - b);
}

void sipround(long *v) {
    v[0] = v[0] + v[1];
    v[1] = rotl64(v[1], 13);
    v[1] = v[1] ^ v[0];
    v[0] = rotl64(v[0], 32);
    v[2] = v[2] + v[3];
    v[3] = rotl64(v[3], 16);
    v[3] = v[3] ^ v[2];
    v[0] = v[0] + v[3];
    v[3] = rotl64(v[3], 21);
    v[3] = v[3] ^ v[0];
    v[2] = v[2] + v[1];
    v[1] = rotl64(v[1], 17);
    v[1] = v[1] ^ v[2];
    v[2] = rotl64(v[2], 32);
}

long make_i64(int hi, int lo) {
    long h = (long)hi;
    long l = (long)((unsigned long)((unsigned int)lo));
    return (h << ((long)32)) | l;
}

long siphash24(long k0, long k1, long *msg, int nwords, long *v) {
    int i;
    long m;
    v[0] = k0 ^ make_i64(1936682341, 1886151033);
    v[1] = k1 ^ make_i64(1685025377, 1852075885);
    v[2] = k0 ^ make_i64(1819895655, 1701995630);
    v[3] = k1 ^ make_i64(1952801890, 2037671283);

    for (i = 0; i < nwords; i = i + 1) {
        m = msg[i];
        v[3] = v[3] ^ m;
        sipround(v);
        sipround(v);
        v[0] = v[0] ^ m;
    }

    v[2] = v[2] ^ ((long)255);
    sipround(v);
    sipround(v);
    sipround(v);
    sipround(v);
    return v[0] ^ v[1] ^ v[2] ^ v[3];
}

extern int benchmark() {
    long *v = (long *)1024;
    long *msg = (long *)1280;
    int rng = 305419896;
    long k0;
    long k1;
    long h;
    int hi;
    int lo;
    int checksum = 314159265;
    int blk;
    int i;

    k0 = make_i64(19088743, -1985229329);
    k1 = make_i64(-19088744, 1985229328);

    for (blk = 0; blk < 64; blk = blk + 1) {
        for (i = 0; i < 8; i = i + 1) {
            rng = rng * 1664525 + 1013904223;
            hi = rng;
            rng = rng * 1664525 + 1013904223;
            lo = rng;
            msg[i] = make_i64(hi, lo);
        }
        h = siphash24(k0, k1, msg, 8, v);
        checksum = (checksum * 16777619) ^ (int)(h ^ lsr64(h, 32));
        k0 = k0 ^ h;
    }
    return checksum;
}
