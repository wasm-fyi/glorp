int iabs_k(int x) {
    return x < 0 ? -x : x;
}

extern int benchmark() {
    int *train_x = (int *)1024;
    int *train_y = (int *)6144;
    int *top_d = (int *)8192;
    int *top_c = (int *)8256;
    int *votes = (int *)8320;
    int *qvec = (int *)8384;
    int N = 192;
    int D = 6;
    int K = 5;
    int C = 4;
    int seed = 10293847;

    for (int i = 0; i < N; i++) {
        int cls = i & 3;
        train_y[i] = cls;
        for (int d = 0; d < D; d++) {
            seed = seed * 1664525 + 1013904223;
            int center = ((cls * 67 + d * 41) & 255);
            train_x[i * D + d] = center + (((seed >> 20) & 63) - 32);
        }
    }

    int digest = 216613626;
    for (int q = 0; q < 64; q++) {
        for (int d = 0; d < D; d++) {
            seed = seed * 1664525 + 1013904223;
            qvec[d] = (seed >> 18) & 255;
        }

        for (int k = 0; k < K; k++) {
            top_d[k] = 1000000000;
            top_c[k] = 0;
        }

        for (int i = 0; i < N; i++) {
            int base = i * D;
            int dist = 0;
            for (int d = 0; d < D; d++) {
                dist += iabs_k(train_x[base + d] - qvec[d]);
            }
            if (dist < top_d[K - 1]) {
                int pos = K - 1;
                for (; pos > 0 && dist < top_d[pos - 1]; ) {
                    top_d[pos] = top_d[pos - 1];
                    top_c[pos] = top_c[pos - 1];
                    pos--;
                }
                top_d[pos] = dist;
                top_c[pos] = train_y[i];
            }
        }

        for (int c = 0; c < C; c++) votes[c] = 0;
        for (int k = 0; k < K; k++) {
            votes[top_c[k]] = votes[top_c[k]] + 1;
        }

        int best_c = 0;
        int best_v = -1;
        for (int c = 0; c < C; c++) {
            if (votes[c] > best_v) {
                best_v = votes[c];
                best_c = c;
            }
        }

        digest = (digest ^ (best_c * 17 + top_d[0])) * 16777619;
    }

    return digest;
}
