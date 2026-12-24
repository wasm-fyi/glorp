int emit_int(char *buf, int pos, int v, int *dig) {
    int n = 0;
    if (v < 0) {
        buf[pos] = (char)45;
        pos++;
        v = -v;
    }
    if (v == 0) {
        buf[pos] = (char)48;
        pos++;
        return pos;
    }
    for (; v > 0 && n < 10; ) {
        dig[n] = v % 10;
        n++;
        v = v / 10;
    }
    for (int i = n - 1; i >= 0; i--) {
        buf[pos] = (char)(48 + dig[i]);
        pos++;
    }
    return pos;
}

extern int benchmark() {
    char *buf = (char *)1024;
    int *dig = (int *)4096;
    int seed = 11992288;
    int digest = 5381;

    for (int r = 0; r < 24; r++) {
        int pos = 0;
        buf[pos] = (char)123; pos++;
        for (int k = 0; k < 12; k++) {
            if (k > 0) { buf[pos] = (char)44; pos++; }
            buf[pos] = (char)34; pos++;
            buf[pos] = (char)(97 + k); pos++;
            buf[pos] = (char)34; pos++;
            buf[pos] = (char)58; pos++;
            buf[pos] = (char)91; pos++;
            for (int j = 0; j < 6; j++) {
                if (j > 0) { buf[pos] = (char)44; pos++; }
                seed = seed * 1664525 + 1013904223;
                int val = ((seed >> 16) & 2047) - 1024;
                pos = emit_int(buf, pos, val, dig);
            }
            buf[pos] = (char)93; pos++;
        }
        buf[pos] = (char)125; pos++;

        int depth = 0;
        int max_depth = 0;
        int in_str = 0;
        int num_cnt = 0;
        int i = 0;
        for (; i < pos; ) {
            int c = (int)buf[i] & 255;
            if (in_str) {
                if (c == 34) in_str = 0;
                i++;
            } else if (c == 34) {
                in_str = 1;
                i++;
            } else if (c == 123 || c == 91) {
                depth++;
                if (depth > max_depth) max_depth = depth;
                i++;
            } else if (c == 125 || c == 93) {
                depth--;
                i++;
            } else if (c == 45 || (c >= 48 && c <= 57)) {
                int neg = 0;
                if (c == 45) {
                    neg = 1;
                    i++;
                }
                int val = 0;
                int digits = 0;
                for (; i < pos; ) {
                    int d = (int)buf[i] & 255;
                    if (d < 48 || d > 57) break;
                    val = val * 10 + (d - 48);
                    digits++;
                    i++;
                }
                if (neg) val = -val;
                if (digits > 0) {
                    num_cnt++;
                    digest = ((digest << 5) + digest) ^ (val * (depth + 1));
                }
            } else {
                i++;
            }
        }
        digest = ((digest << 5) + digest) ^ (depth * 13 + max_depth * 7 + num_cnt);
    }

    return digest;
}
