int cbor_put_head(char *buf, int pos, int major, int val) {
    int hi = (major & 7) << 5;
    if (val < 24) {
        buf[pos] = (char)(hi | val);
        return pos + 1;
    } else if (val < 256) {
        buf[pos] = (char)(hi | 24);
        buf[pos + 1] = (char)(val & 255);
        return pos + 2;
    } else if (val < 65536) {
        buf[pos] = (char)(hi | 25);
        buf[pos + 1] = (char)((val >> 8) & 255);
        buf[pos + 2] = (char)(val & 255);
        return pos + 3;
    } else {
        buf[pos] = (char)(hi | 26);
        buf[pos + 1] = (char)((val >> 24) & 255);
        buf[pos + 2] = (char)((val >> 16) & 255);
        buf[pos + 3] = (char)((val >> 8) & 255);
        buf[pos + 4] = (char)(val & 255);
        return pos + 5;
    }
}

int cbor_get_head(char *buf, int pos, int *out_major, int *out_val) {
    int b = buf[pos] & 255;
    int ai = b & 31;
    out_major[0] = (b >> 5) & 7;
    if (ai < 24) {
        out_val[0] = ai;
        return pos + 1;
    } else if (ai == 24) {
        out_val[0] = buf[pos + 1] & 255;
        return pos + 2;
    } else if (ai == 25) {
        out_val[0] = ((buf[pos + 1] & 255) << 8) | (buf[pos + 2] & 255);
        return pos + 3;
    } else {
        out_val[0] = ((buf[pos + 1] & 255) << 24) | ((buf[pos + 2] & 255) << 16)
                   | ((buf[pos + 3] & 255) << 8) | (buf[pos + 4] & 255);
        return pos + 5;
    }
}

extern int benchmark() {
    char *buf = (char *)1024;
    int *out_m = (int *)20000;
    int *out_v = (int *)20016;
    int round;
    int seed = 77112233;
    int acc = -2128831035;

    for (round = 0; round < 64; round++) {
        int pos = 0;
        int pairs = 16;
        int i;
        int dec_pos = 0;
        int sum = 0;

        pos = cbor_put_head(buf, pos, 5, pairs);
        for (i = 0; i < pairs; i++) {
            int k = i * 3 + round;
            int arr_len = 4 + (i & 3);
            int j;
            pos = cbor_put_head(buf, pos, 0, k);
            pos = cbor_put_head(buf, pos, 4, arr_len);
            for (j = 0; j < arr_len; j++) {
                int v;
                seed = seed * 1664525 + 1013904223;
                v = (seed >> 12) & 131071;
                pos = cbor_put_head(buf, pos, 0, v);
            }
        }

        dec_pos = cbor_get_head(buf, dec_pos, out_m, out_v);
        if (out_m[0] == 5) {
            int n_pairs = out_v[0];
            for (i = 0; i < n_pairs; i++) {
                int key;
                int arr_len;
                int j;
                dec_pos = cbor_get_head(buf, dec_pos, out_m, out_v);
                key = out_v[0];
                dec_pos = cbor_get_head(buf, dec_pos, out_m, out_v);
                arr_len = out_v[0];
                for (j = 0; j < arr_len; j++) {
                    dec_pos = cbor_get_head(buf, dec_pos, out_m, out_v);
                    sum += key + out_v[0];
                }
            }
        }
        acc = (acc ^ (sum + pos + dec_pos)) * 16777619;
    }
    return acc;
}
