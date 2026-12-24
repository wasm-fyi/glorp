int mix_hash(int x) {
    x = x ^ (x >> 16);
    x = x * 73244475;
    x = x ^ (x >> 15);
    x = x * 73244475;
    x = x ^ (x >> 16);
    return x & 2147483647;
}

extern int benchmark() {
    int *ring_h = (int *)1024;
    int *ring_s = (int *)2048;
    int *counts = (int *)3072;
    int shards = 16;
    int vnodes = 8;
    int total = shards * vnodes;
    int i;
    int j;

    for (i = 0; i < shards; i = i + 1) {
        counts[i] = 0;
        for (j = 0; j < vnodes; j = j + 1) {
            int idx = i * vnodes + j;
            ring_h[idx] = mix_hash(i * 1009 + j * 9176 + 17);
            ring_s[idx] = i;
        }
    }

    for (i = 1; i < total; i = i + 1) {
        int kh = ring_h[i];
        int ks = ring_s[i];
        j = i - 1;
        for (; j >= 0 && ring_h[j] > kh; ) {
            ring_h[j + 1] = ring_h[j];
            ring_s[j + 1] = ring_s[j];
            j = j - 1;
        }
        ring_h[j + 1] = kh;
        ring_s[j + 1] = ks;
    }

    int acc = 0;
    for (i = 0; i < 1024; i = i + 1) {
        int h = mix_hash(i * 26544357 + 997);
        int lo = 0;
        int hi = total;
        for (; lo < hi; ) {
            int mid = (lo + hi) >> 1;
            if (ring_h[mid] < h) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if (lo == total) {
            lo = 0;
        }
        int s = ring_s[lo];
        counts[s] = counts[s] + 1;
        acc = (acc * 33 + s + (h & 255)) & 2147483647;
    }

    for (i = 0; i < shards; i = i + 1) {
        acc = acc ^ (counts[i] * (i + 11));
    }
    return acc;
}
