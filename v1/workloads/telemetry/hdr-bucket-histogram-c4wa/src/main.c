int hdr_bucket(int val) {
    int v = val;
    int exp = 0;
    if (v < 0) v = 0;
    if (v < 16) return v;
    for (; v >= 32; ) {
        v = v >> 1;
        exp++;
    }
    return (exp + 1) * 16 + (v - 16);
}

int hdr_value(int idx) {
    if (idx < 16) return idx;
    int exp = (idx >> 4) - 1;
    int sub = idx & 15;
    return (16 + sub) << exp;
}

extern int benchmark() {
    int *buckets = (int *)1024;
    int num_buckets = 512;
    int batch;
    int seed = 31415926;
    int acc = -2128831035;

    for (batch = 0; batch < 16; batch++) {
        int i;
        int total = 2048;
        int cum = 0;
        int p50 = 0;
        int p95 = 0;
        int p99 = 0;

        for (i = 0; i < num_buckets; i++) buckets[i] = 0;

        for (i = 0; i < total; i++) {
            int r;
            int lat;
            int b;
            seed = seed * 1664525 + 1013904223;
            r = (seed >> 16) & 1023;
            if (r < 750) lat = (r & 63) + 12;
            else if (r < 960) lat = 120 + ((r & 127) * 5);
            else lat = 1500 + ((r & 63) * 180);
            b = hdr_bucket(lat);
            if (b >= num_buckets) b = num_buckets - 1;
            buckets[b]++;
        }

        for (i = 0; i < num_buckets; i++) {
            cum += buckets[i];
            if (p50 == 0 && cum * 100 >= total * 50) p50 = hdr_value(i);
            if (p95 == 0 && cum * 100 >= total * 95) p95 = hdr_value(i);
            if (p99 == 0 && cum * 100 >= total * 99) p99 = hdr_value(i);
        }
        acc = (acc ^ (p50 * 7 + p95 * 13 + p99 * 29)) * 16777619;
    }
    return acc;
}
