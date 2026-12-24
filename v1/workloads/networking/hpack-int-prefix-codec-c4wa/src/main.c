int hpack_encode(char *buf, int pos, int val, int nbits) {
    int max_p = (1 << nbits) - 1;
    if (val < max_p) {
        buf[pos] = (char)val;
        pos++;
        return pos;
    }
    buf[pos] = (char)max_p;
    pos++;
    val -= max_p;
    for (; val >= 128; ) {
        buf[pos] = (char)((val & 127) | 128);
        pos++;
        val = val >> 7;
    }
    buf[pos] = (char)val;
    pos++;
    return pos;
}

int hpack_decode(char *buf, int pos, int nbits, int *next_pos) {
    int max_p = (1 << nbits) - 1;
    int val = ((int)buf[pos] & 255) & max_p;
    pos++;
    if (val < max_p) {
        next_pos[0] = pos;
        return val;
    }
    int shift = 0;
    for (; 1; ) {
        int b = (int)buf[pos] & 255;
        pos++;
        val += (b & 127) << shift;
        shift += 7;
        if ((b & 128) == 0 || shift >= 28) break;
    }
    next_pos[0] = pos;
    return val;
}

extern int benchmark() {
    char *buf = (char *)1024;
    int *static_wt = (int *)2048;
    int *next_pos = (int *)2560;

    for (int i = 0; i < 64; i++) {
        static_wt[i] = 10 + ((i * 19 + 7) & 63);
    }

    int seed = 91827364;
    int digest = 5381;
    int ok_cnt = 0;

    for (int i = 0; i < 512; i++) {
        seed = seed * 1664525 + 1013904223;
        int nbits = 4 + (i & 3);
        int val = 0;
        if ((i & 3) == 0) val = (seed >> 20) & 63;
        else if ((i & 3) == 1) val = (seed >> 16) & 1023;
        else val = (seed >> 12) & 65535;

        int end_p = hpack_encode(buf, 0, val, nbits);
        int dec = hpack_decode(buf, 0, nbits, next_pos);
        if (dec == val && next_pos[0] == end_p) {
            ok_cnt++;
        }
        int idx = (dec % 61) + 1;
        digest = ((digest << 5) + digest) ^ (dec + static_wt[idx] + end_p * 7);
    }

    return digest ^ (ok_cnt * 131071);
}
