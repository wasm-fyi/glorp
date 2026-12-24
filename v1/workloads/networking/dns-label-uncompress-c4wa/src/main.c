int decode_name(char *wire, int wire_len, int off, char *out, int max_out) {
    int pos = off;
    int opos = 0;
    int jumps = 0;
    for (; pos >= 0 && pos < wire_len; ) {
        int b = (int)wire[pos] & 255;
        if (b == 0) {
            break;
        }
        if ((b & 192) == 192) {
            if (pos + 1 >= wire_len) return -1;
            int b2 = (int)wire[pos + 1] & 255;
            int ptr = ((b & 63) << 8) | b2;
            jumps++;
            if (jumps > 8 || ptr >= wire_len) return -1;
            pos = ptr;
        } else {
            int len = b;
            pos++;
            if (pos + len > wire_len) return -1;
            if (opos > 0 && opos < max_out) {
                out[opos] = (char)46;
                opos++;
            }
            for (int i = 0; i < len; i++) {
                if (opos < max_out) {
                    out[opos] = wire[pos + i];
                    opos++;
                }
            }
            pos += len;
        }
    }
    return opos;
}

extern int benchmark() {
    char *wire = (char *)1024;
    char *out = (char *)2048;
    int *starts = (int *)3072;
    int p = 0;

    wire[p] = (char)3; p++;
    wire[p] = (char)99; p++;
    wire[p] = (char)111; p++;
    wire[p] = (char)109; p++;
    wire[p] = (char)0; p++;
    int off_com = 0;

    int off_ex = p;
    wire[p] = (char)7; p++;
    for (int i = 0; i < 7; i++) {
        wire[p] = (char)(97 + i);
        p++;
    }
    wire[p] = (char)192; p++;
    wire[p] = (char)off_com; p++;

    int off_api = p;
    wire[p] = (char)3; p++;
    wire[p] = (char)97; p++;
    wire[p] = (char)112; p++;
    wire[p] = (char)105; p++;
    wire[p] = (char)192; p++;
    wire[p] = (char)off_ex; p++;

    int seed = 45678912;
    int nq = 48;
    for (int q = 0; q < nq; q++) {
        starts[q] = p;
        seed = seed * 1664525 + 1013904223;
        int llen = 2 + ((seed >> 18) & 5);
        wire[p] = (char)llen; p++;
        for (int i = 0; i < llen; i++) {
            seed = seed * 1664525 + 1013904223;
            wire[p] = (char)(97 + ((seed >> 16) & 15));
            p++;
        }
        int target = (q % 3 == 0) ? off_api : ((q % 3 == 1) ? off_ex : off_com);
        wire[p] = (char)192; p++;
        wire[p] = (char)target; p++;
    }

    int digest = 216613626;
    for (int pass = 0; pass < 8; pass++) {
        for (int q = 0; q < nq; q++) {
            int nlen = decode_name(wire, p, starts[q], out, 250);
            if (nlen > 0) {
                for (int i = 0; i < nlen; i++) {
                    digest = (digest ^ ((int)out[i] & 255)) * 16777619;
                }
            }
        }
    }

    return digest;
}
