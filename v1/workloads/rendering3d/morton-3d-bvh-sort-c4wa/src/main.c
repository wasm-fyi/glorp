int part1by2(int n) {
    n = n & 1023;
    n = (n ^ (n << 16)) & 50331903;
    n = (n ^ (n << 8)) & 50393103;
    n = (n ^ (n << 4)) & 51130563;
    n = (n ^ (n << 2)) & 153391689;
    return n;
}

extern int benchmark() {
    int *codes = (int *)1024;
    int *ids = (int *)4096;
    int *tc = (int *)8192;
    int *ti = (int *)12288;
    int *hist = (int *)16384;
    int n = 512;
    int seed = 47291836;
    int digest = 216613626;

    for (int round = 0; round < 6; round++) {
        for (int i = 0; i < n; i++) {
            seed = seed * 1664525 + 1013904223;
            int x = (seed >> 20) & 1023;
            seed = seed * 1664525 + 1013904223;
            int y = (seed >> 20) & 1023;
            seed = seed * 1664525 + 1013904223;
            int z = (seed >> 20) & 1023;
            codes[i] = (part1by2(x) << 2) | (part1by2(y) << 1) | part1by2(z);
            ids[i] = i;
        }

        for (int pass = 0; pass < 4; pass++) {
            int shift = pass * 8;
            for (int b = 0; b < 256; b++) hist[b] = 0;
            for (int i = 0; i < n; i++) {
                int bucket = (codes[i] >> shift) & 255;
                hist[bucket] = hist[bucket] + 1;
            }
            int sum = 0;
            for (int b = 0; b < 256; b++) {
                int c = hist[b];
                hist[b] = sum;
                sum += c;
            }
            for (int i = 0; i < n; i++) {
                int bucket = (codes[i] >> shift) & 255;
                int dst = hist[bucket];
                hist[bucket] = dst + 1;
                tc[dst] = codes[i];
                ti[dst] = ids[i];
            }
            for (int i = 0; i < n; i++) {
                codes[i] = tc[i];
                ids[i] = ti[i];
            }
        }

        int sorted_ok = 1;
        for (int i = 1; i < n; i++) {
            if (codes[i] < codes[i - 1]) sorted_ok = 0;
            digest = (digest ^ (codes[i] ^ (ids[i] * 31))) * 16777619;
        }
        digest = (digest ^ sorted_ok) * 16777619;
    }

    return digest;
}
