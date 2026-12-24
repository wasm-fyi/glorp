int lsr32(int x, int r) {
    return (int)(((unsigned int)x) >> ((unsigned int)r));
}

void xtea_encipher(int *v, int *k) {
    int v0 = v[0];
    int v1 = v[1];
    int sum = 0;
    int delta = -1640531527;
    int i;

    for (i = 0; i < 32; i = i + 1) {
        v0 = v0 + ((((v1 << 4) ^ lsr32(v1, 5)) + v1) ^ (sum + k[sum & 3]));
        sum = sum + delta;
        v1 = v1 + ((((v0 << 4) ^ lsr32(v0, 5)) + v0) ^ (sum + k[lsr32(sum, 11) & 3]));
    }
    v[0] = v0;
    v[1] = v1;
}

extern int benchmark() {
    int *k = (int *)1024;
    int *state = (int *)1088;
    int rng = 1144201745;
    int checksum = 1779033703;
    int m;
    int blk;

    for (m = 0; m < 4; m = m + 1) {
        k[0] = 271828182 + m * 1013904223;
        k[1] = 314159265 + m * 1664525;
        k[2] = 1618033988 + m * 65521;
        k[3] = 1414213562 + m * 997;

        state[0] = 0;
        state[1] = 0;
        for (blk = 0; blk < 128; blk = blk + 1) {
            rng = rng * 1664525 + 1013904223;
            state[0] = state[0] ^ rng;
            rng = rng * 1664525 + 1013904223;
            state[1] = state[1] ^ rng;
            xtea_encipher(state, k);
        }
        checksum = (checksum * 16777619) ^ state[0] ^ (state[1] * 31);
    }
    return checksum;
}
