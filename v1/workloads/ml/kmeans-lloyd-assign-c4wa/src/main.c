extern int benchmark() {
    int *pts = (int *)1024;
    int *cent = (int *)6144;
    int *assign = (int *)7168;
    int *sums = (int *)8192;
    int *cnt = (int *)9216;
    int N = 256;
    int K = 8;
    int D = 4;
    int seed = 66554433;

    for (int i = 0; i < N; i++) {
        int cluster = i & 7;
        for (int d = 0; d < D; d++) {
            seed = seed * 1664525 + 1013904223;
            int base = ((cluster * 37 + d * 53) & 255) * 4;
            int noise = ((seed >> 20) & 127) - 64;
            pts[i * D + d] = base + noise;
        }
    }

    for (int k = 0; k < K; k++) {
        for (int d = 0; d < D; d++) {
            cent[k * D + d] = pts[(k * 29) * D + d];
        }
    }

    for (int iter = 0; iter < 12; iter++) {
        for (int k = 0; k < K; k++) {
            cnt[k] = 0;
            for (int d = 0; d < D; d++) sums[k * D + d] = 0;
        }

        for (int i = 0; i < N; i++) {
            int pbase = i * D;
            int best_k = 0;
            int best_dist = 2000000000;
            for (int k = 0; k < K; k++) {
                int cbase = k * D;
                int dist = 0;
                for (int d = 0; d < D; d++) {
                    int diff = pts[pbase + d] - cent[cbase + d];
                    dist += diff * diff;
                }
                if (dist < best_dist) {
                    best_dist = dist;
                    best_k = k;
                }
            }
            assign[i] = best_k;
            cnt[best_k] = cnt[best_k] + 1;
            for (int d = 0; d < D; d++) {
                sums[best_k * D + d] += pts[pbase + d];
            }
        }

        for (int k = 0; k < K; k++) {
            if (cnt[k] > 0) {
                for (int d = 0; d < D; d++) {
                    cent[k * D + d] = sums[k * D + d] / cnt[k];
                }
            }
        }
    }

    int digest = 5381;
    for (int k = 0; k < K * D; k++) {
        digest = ((digest << 5) + digest) ^ cent[k];
    }
    for (int i = 0; i < N; i++) {
        digest = ((digest << 5) + digest) ^ assign[i];
    }
    return digest;
}
