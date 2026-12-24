int mix32(int x) {
    x = (x ^ (x >> 16)) * 73244475;
    x = (x ^ (x >> 16)) * 73244475;
    x = x ^ (x >> 16);
    return x;
}

extern int benchmark() {
    int *seq = (int *)1024;
    int *hashes = (int *)10240;
    int len = 2048;
    int k = 9;
    int w = 12;
    int mask = (1 << (2 * k)) - 1;
    int shift = 2 * (k - 1);
    int rng = 305419896;
    int i;
    int j;
    int fwd = 0;
    int rev = 0;
    int base;
    int canon;
    int num_kmers = len - k + 1;
    int best_h;
    int best_p;
    int last_p = -1;
    int checksum = (-2128831035);

    for (i = 0; i < len; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        seq[i] = (int)((rng >> 28) & 3);
    }

    for (i = 0; i < len; i = i + 1) {
        base = seq[i];
        fwd = ((fwd << 2) | base) & mask;
        rev = (rev >> 2) | ((3 - base) << shift);
        if (i >= k - 1) {
            canon = fwd;
            if (rev < canon) {
                canon = rev;
            }
            hashes[i - k + 1] = mix32((int)canon);
        }
    }

    for (i = 0; i <= num_kmers - w; i = i + 1) {
        best_h = hashes[i];
        best_p = i;
        for (j = 1; j < w; j = j + 1) {
            if (hashes[i + j] < best_h) {
                best_h = hashes[i + j];
                best_p = i + j;
            }
        }
        if (best_p != last_p) {
            checksum = (checksum ^ best_h) * 16777619;
            checksum = checksum ^ (int)best_p;
            last_p = best_p;
        }
    }
    return (int)checksum;
}
