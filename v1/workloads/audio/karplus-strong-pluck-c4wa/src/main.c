int lcg_next(int *state) {
    int s = *state;
    s = s * 1664525 + 1013904223;
    *state = s;
    return (int)(s >> 16);
}

int pluck_string(int *delay, int len, int samples, int *rng) {
    int i;
    int pos = 0;
    int next;
    int out;
    int acc = 0;

    for (i = 0; i < len; i = i + 1) {
        delay[i] = (lcg_next(rng) & 4095) - 2048;
    }

    for (i = 0; i < samples; i = i + 1) {
        next = pos + 1;
        if (next >= len) {
            next = 0;
        }
        out = delay[pos];
        delay[pos] = ((out + delay[next]) * 255) >> 9;
        acc = (acc * 31) ^ (out + i);
        pos = next;
    }
    return acc;
}

extern int benchmark() {
    int *delay = (int *)1024;
    int *lens = (int *)4096;
    int *rng = (int *)5120;
    int s;
    int checksum = 324478056;

    *rng = (-1640531527);
    lens[0] = 47;
    lens[1] = 61;
    lens[2] = 73;
    lens[3] = 89;
    lens[4] = 107;
    lens[5] = 127;
    lens[6] = 149;
    lens[7] = 173;

    for (s = 0; s < 8; s = s + 1) {
        checksum = (checksum * 16777619) ^ pluck_string(delay, lens[s], 1200, rng);
    }
    return checksum;
}
