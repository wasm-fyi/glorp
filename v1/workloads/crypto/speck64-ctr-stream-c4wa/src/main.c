int rotr32(int x, int r) {
    return (int)(((unsigned int)x) >> ((unsigned int)r)) | (x << (32 - r));
}

int rotl32(int x, int r) {
    return (x << r) | (int)(((unsigned int)x) >> ((unsigned int)(32 - r)));
}

void speck64_expand(int *k_init, int *rk, int *l) {
    int k = k_init[0];
    int i;
    l[0] = k_init[1];
    l[1] = k_init[2];
    l[2] = k_init[3];
    rk[0] = k;
    for (i = 0; i < 26; i = i + 1) {
        l[i + 3] = (k + rotr32(l[i], 8)) ^ i;
        k = rotl32(k, 3) ^ l[i + 3];
        rk[i + 1] = k;
    }
}

void speck64_block(int *rk, int x, int y, int *out) {
    int i;
    for (i = 0; i < 27; i = i + 1) {
        x = (rotr32(x, 8) + y) ^ rk[i];
        y = rotl32(y, 3) ^ x;
    }
    out[0] = x;
    out[1] = y;
}

extern int benchmark() {
    int *k_init = (int *)1024;
    int *rk = (int *)1088;
    int *l = (int *)1280;
    int *ks = (int *)1536;
    int *payload = (int *)2048;
    int rng = 987654321;
    int nonce = -1831433054;
    int checksum = 314159265;
    int n = 512;
    int i;

    k_init[0] = 50462976;
    k_init[1] = 185207048;
    k_init[2] = 319951120;
    k_init[3] = 454695192;
    speck64_expand(k_init, rk, l);

    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        payload[i] = rng;
    }

    for (i = 0; i < n; i = i + 2) {
        speck64_block(rk, nonce, i >> 1, ks);
        payload[i] = payload[i] ^ ks[0];
        payload[i + 1] = payload[i + 1] ^ ks[1];
        checksum = (checksum * 16777619) ^ payload[i] ^ (payload[i + 1] * 17);
    }
    return checksum;
}
