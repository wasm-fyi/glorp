int clamp_i8(int v) {
    if (v < -128) return -128;
    if (v > 127) return 127;
    return v;
}

extern int benchmark() {
    char *A = (char *)1024;
    char *B = (char *)2048;
    int *bias = (int *)4096;
    int *shift = (int *)4608;
    char *C = (char *)5120;
    int M = 24;
    int K = 32;
    int N = 24;
    int seed = 33445566;
    int digest = 216613626;

    for (int batch = 0; batch < 6; batch++) {
        for (int i = 0; i < M * K; i++) {
            seed = seed * 1664525 + 1013904223;
            A[i] = (char)(((seed >> 20) & 127) - 64);
        }
        for (int i = 0; i < K * N; i++) {
            seed = seed * 1664525 + 1013904223;
            B[i] = (char)(((seed >> 20) & 127) - 64);
        }
        for (int j = 0; j < N; j++) {
            seed = seed * 1664525 + 1013904223;
            bias[j] = ((seed >> 18) & 511) - 256;
            shift[j] = 5 + (j & 3);
        }

        for (int i = 0; i < M; i++) {
            int arow = i * K;
            int crow = i * N;
            for (int j = 0; j < N; j++) {
                int acc = bias[j];
                for (int k = 0; k < K; k++) {
                    int av = (int)A[arow + k];
                    int bv = (int)B[k * N + j];
                    acc += av * bv;
                }
                int rq = clamp_i8(acc >> shift[j]);
                C[crow + j] = (char)rq;
                digest = (digest ^ (rq & 255)) * 16777619;
            }
        }
    }

    return digest;
}
