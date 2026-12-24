int mix32(int x) {
    x = x ^ ((x >> 16) & 65535);
    x = x * 224682251;
    x = x ^ ((x >> 13) & 524287);
    x = x * 326648991;
    x = x ^ ((x >> 16) & 65535);
    return x;
}

int clz26(int x) {
    int n = 1;
    int bit = 1 << 25;
    for (; bit > 0 && (x & bit) == 0; ) {
        n++;
        bit = bit >> 1;
    }
    return n;
}

extern int benchmark() {
    int *reg = (int *)1024;
    int m = 64;
    int total_est = 0;

    for (int s = 0; s < 12; s++) {
        for (int i = 0; i < m; i++) reg[i] = 0;

        int unique_mod = 80 + s * 190;
        int stream_len = 1200 + s * 200;
        int seed = 10007 + s * 9973;

        for (int i = 0; i < stream_len; i++) {
            seed = seed * 1664525 + 1013904223;
            int key = ((seed >> 12) & 65535) % unique_mod;
            int h = mix32(key ^ (s * 7919));
            int bucket = (h >> 26) & 63;
            int rem = h & ((1 << 26) - 1);
            int rho = clz26(rem);
            if (rho > reg[bucket]) {
                reg[bucket] = rho;
            }
        }

        int inv_sum = 0;
        int zeros = 0;
        for (int i = 0; i < m; i++) {
            int r = reg[i];
            if (r == 0) zeros++;
            if (r < 24) inv_sum += (1 << (24 - r));
        }

        if (inv_sum <= 0) inv_sum = 1;
        int alpha_m2 = 2905;
        int est = (alpha_m2 * (1 << 14)) / (inv_sum >> 10 > 0 ? (inv_sum >> 10) : 1);
        if (zeros > 0 && est < 160) {
            est = m * (m - zeros) / zeros;
        }
        total_est = total_est * 31 + est;
    }

    return total_est;
}
