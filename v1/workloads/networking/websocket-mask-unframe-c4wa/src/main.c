extern int benchmark() {
    char *buf = (char *)1024;
    char *mask = (char *)2560;
    int seed = 60708090;
    int digest = 216613626;
    int total_bytes = 0;

    for (int f = 0; f < 128; f++) {
        seed = seed * 1664525 + 1013904223;
        int opcode = 1 + (f & 1);
        int plen = 16 + ((seed >> 16) & 255);
        int pos = 0;

        buf[pos] = (char)(128 | opcode); pos++;
        if (plen < 126) {
            buf[pos] = (char)(128 | plen); pos++;
        } else {
            buf[pos] = (char)(128 | 126); pos++;
            buf[pos] = (char)((plen >> 8) & 255); pos++;
            buf[pos] = (char)(plen & 255); pos++;
        }

        for (int i = 0; i < 4; i++) {
            seed = seed * 1664525 + 1013904223;
            char mk = (char)((seed >> 16) & 255);
            buf[pos] = mk; pos++;
            mask[i] = mk;
        }

        for (int i = 0; i < plen; i++) {
            seed = seed * 1664525 + 1013904223;
            int raw = (seed >> 18) & 255;
            buf[pos] = (char)(raw ^ ((int)mask[i & 3] & 255));
            pos++;
        }

        int rpos = 0;
        int b0 = (int)buf[rpos] & 255; rpos++;
        int b1 = (int)buf[rpos] & 255; rpos++;
        int masked = (b1 >> 7) & 1;
        int rlen = b1 & 127;
        if (rlen == 126) {
            int hi = (int)buf[rpos] & 255; rpos++;
            int lo = (int)buf[rpos] & 255; rpos++;
            rlen = (hi << 8) | lo;
        }

        int mk0 = (int)buf[rpos] & 255; rpos++;
        int mk1 = (int)buf[rpos] & 255; rpos++;
        int mk2 = (int)buf[rpos] & 255; rpos++;
        int mk3 = (int)buf[rpos] & 255; rpos++;

        if (masked) {
            for (int i = 0; i < rlen; i++) {
                int k = (i & 3) == 0 ? mk0 : ((i & 3) == 1 ? mk1 : ((i & 3) == 2 ? mk2 : mk3));
                int v = ((int)buf[rpos + i] & 255) ^ k;
                buf[rpos + i] = (char)v;
                digest = (digest ^ v) * 16777619;
            }
        }
        total_bytes += rlen + (b0 & 15);
    }

    return digest ^ (total_bytes * 65537);
}
