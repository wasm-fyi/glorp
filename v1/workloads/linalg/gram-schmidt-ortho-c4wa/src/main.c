int isqrt(int x) {
    if (x <= 0) return 0;
    int r = 1;
    for (; r * r < x && r < 46340; ) {
        r = r << 1;
    }
    for (int it = 0; it < 10; it++) {
        if (r == 0) return 1;
        int nr = (r + x / r) >> 1;
        if (nr >= r) break;
        r = nr;
    }
    return r;
}

extern int benchmark() {
    int *V = (int *)1024;
    int K = 12;
    int D = 16;
    int seed = 77889900;
    int digest = 5381;

    for (int trial = 0; trial < 8; trial++) {
        for (int i = 0; i < K; i++) {
            for (int d = 0; d < D; d++) {
                seed = seed * 1664525 + 1013904223;
                int val = ((seed >> 18) & 511) - 256;
                if (i == d) val += 512;
                V[i * D + d] = val;
            }
        }

        for (int i = 0; i < K; i++) {
            int norm2 = 0;
            for (int d = 0; d < D; d++) {
                int v = V[i * D + d];
                norm2 += v * v;
            }
            int norm = isqrt(norm2);
            if (norm < 1) norm = 1;
            for (int d = 0; d < D; d++) {
                V[i * D + d] = (V[i * D + d] * 1024) / norm;
            }

            for (int j = i + 1; j < K; j++) {
                int dot = 0;
                for (int d = 0; d < D; d++) {
                    dot += (V[i * D + d] * V[j * D + d]) >> 10;
                }
                for (int d = 0; d < D; d++) {
                    V[j * D + d] -= (dot * V[i * D + d]) >> 10;
                }
            }
        }

        for (int i = 0; i < K * D; i++) {
            digest = ((digest << 5) + digest) ^ V[i];
        }
    }

    return digest;
}
