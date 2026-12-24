int b64_enc_char(int v) {
    if (v < 26) return 65 + v;
    if (v < 52) return 97 + (v - 26);
    if (v < 62) return 48 + (v - 52);
    if (v == 62) return 45;
    return 95;
}

int b64_dec_char(int c) {
    if (c >= 65 && c <= 90) return c - 65;
    if (c >= 97 && c <= 122) return c - 97 + 26;
    if (c >= 48 && c <= 57) return c - 48 + 52;
    if (c == 45) return 62;
    if (c == 95) return 63;
    return -1;
}

int b64_encode(char *src, int len, char *dst) {
    int i = 0;
    int j = 0;
    for (; i + 2 < len; i += 3) {
        int b0 = src[i] & 255;
        int b1 = src[i + 1] & 255;
        int b2 = src[i + 2] & 255;
        int n = (b0 << 16) | (b1 << 8) | b2;
        dst[j] = (char)b64_enc_char((n >> 18) & 63);
        dst[j + 1] = (char)b64_enc_char((n >> 12) & 63);
        dst[j + 2] = (char)b64_enc_char((n >> 6) & 63);
        dst[j + 3] = (char)b64_enc_char(n & 63);
        j += 4;
    }
    if (i < len) {
        int b0 = src[i] & 255;
        int b1 = (i + 1 < len) ? (src[i + 1] & 255) : 0;
        int n = (b0 << 16) | (b1 << 8);
        dst[j] = (char)b64_enc_char((n >> 18) & 63);
        dst[j + 1] = (char)b64_enc_char((n >> 12) & 63);
        j += 2;
        if (i + 1 < len) {
            dst[j] = (char)b64_enc_char((n >> 6) & 63);
            j++;
        }
    }
    return j;
}

int b64_decode(char *src, int len, char *dst) {
    int i = 0;
    int j = 0;
    for (; i + 3 < len; i += 4) {
        int v0 = b64_dec_char(src[i] & 255);
        int v1 = b64_dec_char(src[i + 1] & 255);
        int v2 = b64_dec_char(src[i + 2] & 255);
        int v3 = b64_dec_char(src[i + 3] & 255);
        int n = (v0 << 18) | (v1 << 12) | (v2 << 6) | v3;
        dst[j] = (char)((n >> 16) & 255);
        dst[j + 1] = (char)((n >> 8) & 255);
        dst[j + 2] = (char)(n & 255);
        j += 3;
    }
    if (i + 1 < len) {
        int v0 = b64_dec_char(src[i] & 255);
        int v1 = b64_dec_char(src[i + 1] & 255);
        dst[j] = (char)(((v0 << 2) | (v1 >> 4)) & 255);
        j++;
        if (i + 2 < len) {
            int v2 = b64_dec_char(src[i + 2] & 255);
            dst[j] = (char)(((v1 << 4) | (v2 >> 2)) & 255);
            j++;
        }
    }
    return j;
}

extern int benchmark() {
    char *raw = (char *)1024;
    char *enc = (char *)4096;
    char *dec = (char *)10000;
    int frame;
    int seed = 33445566;
    int acc = -2128831035;

    for (frame = 0; frame < 48; frame++) {
        int len = 180 + (frame % 29);
        int i;
        int elen;
        int dlen;
        int mismatch = 0;
        for (i = 0; i < len; i++) {
            seed = seed * 1664525 + 1013904223;
            raw[i] = (char)((seed >> 16) & 255);
        }
        elen = b64_encode(raw, len, enc);
        dlen = b64_decode(enc, elen, dec);
        if (dlen != len) mismatch++;
        for (i = 0; i < len; i++) {
            if ((raw[i] & 255) != (dec[i] & 255)) mismatch++;
            acc = (acc ^ (enc[i] & 255)) * 16777619;
        }
        acc = (acc ^ (mismatch * 997 + elen)) * 16777619;
    }
    return acc;
}
