int mp_pack_int(char *buf, int pos, int v) {
    if (v >= 0 && v <= 127) {
        buf[pos] = (char)v;
        return pos + 1;
    } else if (v >= -32 && v < 0) {
        buf[pos] = (char)(224 | (v & 31));
        return pos + 1;
    } else if (v >= 0 && v <= 255) {
        buf[pos] = (char)204;
        buf[pos + 1] = (char)v;
        return pos + 2;
    } else if (v >= 0 && v <= 65535) {
        buf[pos] = (char)205;
        buf[pos + 1] = (char)((v >> 8) & 255);
        buf[pos + 2] = (char)(v & 255);
        return pos + 3;
    } else {
        buf[pos] = (char)210;
        buf[pos + 1] = (char)((v >> 24) & 255);
        buf[pos + 2] = (char)((v >> 16) & 255);
        buf[pos + 3] = (char)((v >> 8) & 255);
        buf[pos + 4] = (char)(v & 255);
        return pos + 5;
    }
}

int mp_unpack_int(char *buf, int pos, int *out_v) {
    int b = buf[pos] & 255;
    if ((b & 128) == 0) {
        out_v[0] = b;
        return pos + 1;
    } else if ((b & 224) == 224) {
        out_v[0] = b - 256;
        return pos + 1;
    } else if (b == 204) {
        out_v[0] = buf[pos + 1] & 255;
        return pos + 2;
    } else if (b == 205) {
        out_v[0] = ((buf[pos + 1] & 255) << 8) | (buf[pos + 2] & 255);
        return pos + 3;
    } else {
        out_v[0] = ((buf[pos + 1] & 255) << 24) | ((buf[pos + 2] & 255) << 16)
                 | ((buf[pos + 3] & 255) << 8) | (buf[pos + 4] & 255);
        return pos + 5;
    }
}

extern int benchmark() {
    char *buf = (char *)1024;
    int *val = (int *)20000;
    int round;
    int seed = 91827364;
    int acc = -2128831035;

    for (round = 0; round < 80; round++) {
        int pos = 0;
        int n_rec = 12;
        int i;
        int rpos = 0;
        int tag;

        buf[pos] = (char)(144 | n_rec);
        pos++;
        for (i = 0; i < n_rec; i++) {
            int fields = 3;
            int k;
            buf[pos] = (char)(128 | fields);
            pos++;
            for (k = 0; k < fields; k++) {
                int v;
                pos = mp_pack_int(buf, pos, k + 1);
                seed = seed * 1664525 + 1013904223;
                v = ((seed >> 12) & 131071) - 1024;
                pos = mp_pack_int(buf, pos, v);
            }
        }

        tag = buf[rpos] & 255;
        rpos++;
        if ((tag & 240) == 144) {
            int cnt = tag & 15;
            for (i = 0; i < cnt; i++) {
                int mtag = buf[rpos] & 255;
                int mcnt = mtag & 15;
                int k;
                rpos++;
                for (k = 0; k < mcnt; k++) {
                    int fk;
                    int fv;
                    rpos = mp_unpack_int(buf, rpos, val);
                    fk = val[0];
                    rpos = mp_unpack_int(buf, rpos, val);
                    fv = val[0];
                    acc = (acc ^ (fk * 17 + fv)) * 16777619;
                }
            }
        }
        acc = (acc ^ (pos + rpos)) * 16777619;
    }
    return acc;
}
