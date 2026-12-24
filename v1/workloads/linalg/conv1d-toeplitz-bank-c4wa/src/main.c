extern int benchmark() {
    int *sig = (int *)1024;
    int *ker = (int *)4096;
    int *out = (int *)6144;
    int len = 256;
    int taps = 17;
    int nker = 8;
    int half = 8;
    int seed = 90908080;
    int digest = 216613626;

    for (int k = 0; k < nker; k++) {
        for (int t = 0; t < taps; t++) {
            seed = seed * 1664525 + 1013904223;
            int w = 9 - (t > half ? t - half : half - t);
            ker[k * taps + t] = ((((seed >> 18) & 127) - 64) * w) / 4;
        }
    }

    for (int frame = 0; frame < 16; frame++) {
        for (int i = 0; i < len; i++) {
            seed = seed * 1664525 + 1013904223;
            sig[i] = ((seed >> 16) & 1023) - 512;
        }

        for (int k = 0; k < nker; k++) {
            int kbase = k * taps;
            for (int i = 0; i < len; i++) {
                int acc = 0;
                for (int t = 0; t < taps; t++) {
                    int idx = i + t - half;
                    if (idx >= 0 && idx < len) {
                        acc += sig[idx] * ker[kbase + t];
                    }
                }
                out[i] = acc >> 7;
            }
            for (int i = 0; i < len; i += 4) {
                digest = (digest ^ out[i]) * 16777619;
            }
        }
    }

    return digest;
}
