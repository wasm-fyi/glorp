int zigzag_enc(int n) {
    return (n << 1) ^ (n >> 31);
}

int zigzag_dec(int z) {
    int hi = (z >> 1) & 2147483647;
    return hi ^ -(z & 1);
}

int put_varint(char *buf, int pos, int val) {
    int v = val;
    for (; (v & ~127) != 0; ) {
        buf[pos] = (char)((v & 127) | 128);
        pos++;
        v = (v >> 7) & 33554431;
    }
    buf[pos] = (char)(v & 127);
    return pos + 1;
}

int get_varint(char *buf, int pos, int *out_val) {
    int res = 0;
    int shift = 0;
    for (; shift < 35; ) {
        int b = buf[pos] & 255;
        pos++;
        res = res | ((b & 127) << shift);
        if ((b & 128) == 0) break;
        shift += 7;
    }
    out_val[0] = res;
    return pos;
}

extern int benchmark() {
    char *msg = (char *)1024;
    char *sub = (char *)12000;
    int *tmp = (int *)20000;
    int round;
    int seed = 55667788;
    int acc = -2128831035;

    for (round = 0; round < 64; round++) {
        int pos = 0;
        int i;
        int end_pos;
        int rpos = 0;

        for (i = 0; i < 16; i++) {
            int spos = 0;
            int id;
            int delta;
            int k;
            seed = seed * 1664525 + 1013904223;
            id = (seed >> 16) & 65535;
            seed = seed * 1664525 + 1013904223;
            delta = ((seed >> 14) & 32767) - 16384;

            spos = put_varint(sub, spos, (1 << 3) | 0);
            spos = put_varint(sub, spos, id);
            spos = put_varint(sub, spos, (2 << 3) | 0);
            spos = put_varint(sub, spos, zigzag_enc(delta));

            pos = put_varint(msg, pos, (3 << 3) | 2);
            pos = put_varint(msg, pos, spos);
            for (k = 0; k < spos; k++) {
                msg[pos + k] = sub[k];
            }
            pos += spos;
        }
        end_pos = pos;

        for (; rpos < end_pos; ) {
            int tag;
            int wtype;
            rpos = get_varint(msg, rpos, tmp);
            tag = tmp[0];
            wtype = tag & 7;
            if (wtype == 2) {
                int slen;
                int send;
                rpos = get_varint(msg, rpos, tmp);
                slen = tmp[0];
                send = rpos + slen;
                for (; rpos < send; ) {
                    int stag;
                    int sval;
                    rpos = get_varint(msg, rpos, tmp);
                    stag = tmp[0] >> 3;
                    rpos = get_varint(msg, rpos, tmp);
                    sval = tmp[0];
                    if (stag == 2) sval = zigzag_dec(sval);
                    acc = (acc ^ (stag * 31 + sval)) * 16777619;
                }
            }
        }
    }
    return acc;
}
