int glob_match(char *s, int slen, char *p, int plen) {
    int si = 0;
    int pi = 0;
    int star_p = -1;
    int star_s = 0;
    for (; si < slen; ) {
        if (pi < plen && ((int)p[pi] == 63 || p[pi] == s[si])) {
            si++;
            pi++;
        } else if (pi < plen && (int)p[pi] == 42) {
            star_p = pi;
            star_s = si;
            pi++;
        } else if (star_p != -1) {
            pi = star_p + 1;
            star_s++;
            si = star_s;
        } else {
            return 0;
        }
    }
    for (; pi < plen && (int)p[pi] == 42; ) pi++;
    return pi == plen ? 1 : 0;
}

extern int benchmark() {
    char *path = (char *)1024;
    char *pat = (char *)2048;
    int seed = 87654321;
    int matches = 0;
    int digest = 216613626;

    for (int q = 0; q < 512; q++) {
        int slen = 0;
        int segs = 2 + (q & 3);
        for (int sg = 0; sg < segs; sg++) {
            if (sg > 0) { path[slen] = (char)47; slen++; }
            seed = seed * 1664525 + 1013904223;
            int w = 3 + ((seed >> 20) & 3);
            for (int i = 0; i < w; i++) {
                seed = seed * 1664525 + 1013904223;
                path[slen] = (char)(97 + ((seed >> 18) & 7));
                slen++;
            }
        }
        path[slen] = (char)46; slen++;
        path[slen] = (char)(99 + (q & 1)); slen++;

        int plen = 0;
        pat[plen] = path[0]; plen++;
        pat[plen] = (char)42; plen++;
        pat[plen] = (char)47; plen++;
        pat[plen] = (char)63; plen++;
        pat[plen] = (char)42; plen++;
        if ((q & 3) != 3) {
            pat[plen] = (char)46; plen++;
            pat[plen] = path[slen - 1]; plen++;
        } else {
            pat[plen] = (char)46; plen++;
            pat[plen] = (char)122; plen++;
        }

        int m = glob_match(path, slen, pat, plen);
        matches += m;
        digest = (digest ^ (m * 97 + slen * 3 + plen)) * 16777619;
    }

    return digest ^ (matches * 65537);
}
