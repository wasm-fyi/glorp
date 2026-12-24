int hash1(int x) {
    x = (x ^ ((x >> 16) & 65535)) * 73244475;
    x = (x ^ ((x >> 16) & 65535)) * 73244475;
    return x ^ ((x >> 16) & 65535);
}

int hash2(int x) {
    x = (x ^ ((x >> 15) & 131071)) * 668265263;
    return x ^ ((x >> 13) & 524287);
}

extern int benchmark() {
    int *bits = (int *)1024;
    int n_words = 64;
    int i;
    int k;
    int key;
    int payload;
    int h1;
    int h2;
    int pos;
    int w;
    int mask;
    int seen;
    int survived = 0;
    int acc = 0;
    int rng = 369258147;
    int checksum = 173205080;

    for (i = 0; i < n_words; i = i + 1) {
        bits[i] = 0;
    }

    for (i = 0; i < 1536; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        if (((rng >> 24) & 3) == 0) {
            key = (rng >> 14) & 255;
        } else {
            key = (rng >> 12) & 2047;
        }
        payload = ((rng >> 6) & 511) + 1;

        h1 = hash1(key);
        h2 = hash2(key) | 1;
        seen = 1;
        for (k = 0; k < 3; k = k + 1) {
            pos = (h1 + k * h2) & 2047;
            w = pos >> 5;
            mask = 1 << (pos & 31);
            if ((bits[w] & mask) == 0) {
                seen = 0;
            }
        }
        if (seen == 0) {
            for (k = 0; k < 3; k = k + 1) {
                pos = (h1 + k * h2) & 2047;
                w = pos >> 5;
                mask = 1 << (pos & 31);
                bits[w] = bits[w] | mask;
            }
            survived = survived + 1;
            acc = acc + payload;
            checksum = (checksum * 16777619) ^ (key * 37 + payload);
        }
    }
    return checksum ^ (survived * 4099 + acc);
}
