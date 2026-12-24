int write_dec(char *buf, int pos, int val) {
    char *rev = (char *)24000;
    int n = 0;
    int v = val;
    int i;
    if (v < 0) {
        buf[pos] = (char)45;
        pos++;
        v = -v;
    }
    if (v == 0) {
        buf[pos] = (char)48;
        return pos + 1;
    }
    for (; v > 0; ) {
        rev[n] = (char)(48 + (v % 10));
        n++;
        v = v / 10;
    }
    for (i = n - 1; i >= 0; i--) {
        buf[pos] = rev[i];
        pos++;
    }
    return pos;
}

int parse_bencode(char *buf, int pos, int limit, int *out_sum) {
    int c;
    if (pos >= limit) return pos;
    c = buf[pos] & 255;
    if (c == 105) {
        int neg = 0;
        int v = 0;
        pos++;
        if (pos < limit && (buf[pos] & 255) == 45) {
            neg = 1;
            pos++;
        }
        for (; pos < limit && (buf[pos] & 255) != 101; pos++) {
            v = v * 10 + ((buf[pos] & 255) - 48);
        }
        if (neg) v = -v;
        out_sum[0] += v;
        return pos + 1;
    } else if (c == 108 || c == 100) {
        pos++;
        for (; pos < limit && (buf[pos] & 255) != 101; ) {
            pos = parse_bencode(buf, pos, limit, out_sum);
        }
        return pos + 1;
    } else if (c >= 48 && c <= 57) {
        int slen = 0;
        int i;
        for (; pos < limit && (buf[pos] & 255) != 58; pos++) {
            slen = slen * 10 + ((buf[pos] & 255) - 48);
        }
        pos++;
        for (i = 0; i < slen && pos < limit; i++) {
            out_sum[0] += (buf[pos] & 255);
            pos++;
        }
        return pos;
    }
    return pos + 1;
}

extern int benchmark() {
    char *buf = (char *)1024;
    int *sum_ptr = (int *)20000;
    int round;
    int seed = 66778899;
    int acc = -2128831035;

    for (round = 0; round < 64; round++) {
        int pos = 0;
        int i;
        buf[pos] = (char)100;
        pos++;
        for (i = 0; i < 12; i++) {
            int j;
            buf[pos] = (char)50;
            buf[pos + 1] = (char)58;
            buf[pos + 2] = (char)(97 + (i & 15));
            buf[pos + 3] = (char)(48 + (i % 10));
            pos += 4;
            buf[pos] = (char)108;
            pos++;
            for (j = 0; j < 4; j++) {
                int v;
                seed = seed * 1664525 + 1013904223;
                v = ((seed >> 16) & 4095) - 2048;
                buf[pos] = (char)105;
                pos++;
                pos = write_dec(buf, pos, v);
                buf[pos] = (char)101;
                pos++;
            }
            buf[pos] = (char)101;
            pos++;
        }
        buf[pos] = (char)101;
        pos++;

        sum_ptr[0] = 0;
        parse_bencode(buf, 0, pos, sum_ptr);
        acc = (acc ^ (sum_ptr[0] + pos)) * 16777619;
    }
    return acc;
}
