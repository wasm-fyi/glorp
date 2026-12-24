int rotr32(int x, int r) {
    return (int)(((unsigned int)x) >> ((unsigned int)r)) | (x << (32 - r));
}

void blake2s_g(int *v, int a, int b, int c, int d, int x, int y) {
    v[a] = v[a] + v[b] + x;
    v[d] = rotr32(v[d] ^ v[a], 16);
    v[c] = v[c] + v[d];
    v[b] = rotr32(v[b] ^ v[c], 12);
    v[a] = v[a] + v[b] + y;
    v[d] = rotr32(v[d] ^ v[a], 8);
    v[c] = v[c] + v[d];
    v[b] = rotr32(v[b] ^ v[c], 7);
}

void blake2s_compress(int *h, int *m, int *iv, int *v, int *perm, int t) {
    int i;
    int r;
    int s;
    for (i = 0; i < 8; i = i + 1) {
        v[i] = h[i];
        v[i + 8] = iv[i];
    }
    v[12] = v[12] ^ t;

    for (r = 0; r < 10; r = r + 1) {
        s = r * 16;
        blake2s_g(v, 0, 4, 8, 12, m[perm[s + 0]], m[perm[s + 1]]);
        blake2s_g(v, 1, 5, 9, 13, m[perm[s + 2]], m[perm[s + 3]]);
        blake2s_g(v, 2, 6, 10, 14, m[perm[s + 4]], m[perm[s + 5]]);
        blake2s_g(v, 3, 7, 11, 15, m[perm[s + 6]], m[perm[s + 7]]);
        blake2s_g(v, 0, 5, 10, 15, m[perm[s + 8]], m[perm[s + 9]]);
        blake2s_g(v, 1, 6, 11, 12, m[perm[s + 10]], m[perm[s + 11]]);
        blake2s_g(v, 2, 7, 8, 13, m[perm[s + 12]], m[perm[s + 13]]);
        blake2s_g(v, 3, 4, 9, 14, m[perm[s + 14]], m[perm[s + 15]]);
    }

    for (i = 0; i < 8; i = i + 1) {
        h[i] = h[i] ^ v[i] ^ v[i + 8];
    }
}

extern int benchmark() {
    int *iv = (int *)1024;
    int *h = (int *)1088;
    int *v = (int *)1152;
    int *m = (int *)1280;
    int *perm = (int *)2048;
    int rng = 135792468;
    int checksum = 0;
    int r;
    int i;
    int blk;

    iv[0] = 1779033703;
    iv[1] = -1150833019;
    iv[2] = 1013904242;
    iv[3] = -1521486534;
    iv[4] = 1359893119;
    iv[5] = -1694144372;
    iv[6] = 528734635;
    iv[7] = 1541459225;

    for (i = 0; i < 8; i = i + 1) {
        h[i] = iv[i];
    }
    h[0] = h[0] ^ 16842784;

    for (r = 0; r < 10; r = r + 1) {
        for (i = 0; i < 16; i = i + 1) {
            perm[r * 16 + i] = (i * (2 * r + 1) + r * 5) & 15;
        }
    }

    for (blk = 0; blk < 32; blk = blk + 1) {
        for (i = 0; i < 16; i = i + 1) {
            rng = rng * 1664525 + 1013904223;
            m[i] = rng;
        }
        blake2s_compress(h, m, iv, v, perm, (blk + 1) * 64);
    }

    for (i = 0; i < 8; i = i + 1) {
        checksum = (checksum * 16777619) ^ h[i];
    }
    return checksum;
}
