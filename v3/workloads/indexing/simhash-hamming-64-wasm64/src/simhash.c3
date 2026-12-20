module simhash;

fn ulong splitmix64_val(ulong x) {
    ulong z = x + 0x9e3779b97f4a7c15UL;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn uint popcount64(ulong x) {
    x = x - ((x >> 1) & 0x5555555555555555UL);
    x = (x & 0x3333333333333333UL) + ((x >> 2) & 0x3333333333333333UL);
    x = (x + (x >> 4)) & 0x0f0f0f0f0f0f0f0fUL;
    return (uint)((x * 0x0101010101010101UL) >> 56);
}

fn uint hamming64(ulong a, ulong b) {
    return popcount64(a ^ b);
}

fn ulong compute_simhash(uint* tokens, int* weights, usz count) {
    int[64] acc;
    for (int b = 0; b < 64; b++) {
        acc[b] = 0;
    }

    for (usz i = 0; i < count; i++) {
        ulong h = splitmix64_val((ulong)tokens[i] * 0x9e3779b97f4a7c15UL + 0x517cc1b727220a95UL);
        int w = weights[i];
        for (int b = 0; b < 64; b++) {
            if (((h >> b) & 1UL) != 0) {
                acc[b] += w;
            } else {
                acc[b] -= w;
            }
        }
    }

    ulong fp = 0;
    for (int b = 0; b < 64; b++) {
        if (acc[b] >= 0) {
            fp |= (1UL << b);
        }
    }
    return fp;
}
